import AppKit
import SwiftUI
import TaskBarCore

/// Owns the meeting panel's window: when it shows, where it sits, how big it is and how it takes
/// and gives back keyboard focus.
///
/// *Where* is decided by `PanelPlacement` in the core, which works on plain display descriptions;
/// this class translates `NSScreen`s into them, carries out the answer and remembers what the user
/// did, per display configuration, in `UserDefaults`.
@MainActor
final class MeetingPanelController: NSObject, NSWindowDelegate, MeetingPanelPresenting {
    /// The heights of the Ready and Done cards, which are not the live panel and have no mode.
    /// The Ready card grows when it has to show why a recording could not start.
    /// The base heights are without the "Also record the screen" row, which only a Mac that can record
    /// the screen draws (macOS 15 and later); `readyHeight` and `readyWithProblemHeight` are with it,
    /// and `cardHeight` decides which applies.
    static let readyBaseHeight: CGFloat = 246
    static let readyWithProblemBaseHeight: CGFloat = 326
    static let readyHeight: CGFloat = readyBaseHeight + CGFloat(AlsoRecordScreenRow.height)
    static let readyWithProblemHeight: CGFloat = readyWithProblemBaseHeight + CGFloat(AlsoRecordScreenRow.height)
    static let doneHeight: CGFloat = 268
    /// What the line naming the step of a recording that is getting ready adds to the Ready card.
    static let preparingStepHeight: CGFloat = 26
    private static let layoutsKey = "meetingPanelLayouts"

    private let panel = MeetingPanel(contentSize: PanelPlacement.defaultSize)
    private let model: MeetingPanelModel
    private let meetings: MeetingsViewModel
    private let settings: SettingsStore
    private let defaults: UserDefaults
    /// The share check, whose result the exposure card shows. Owned by the environment, so the
    /// views get it from the same place as everything else.
    private let shareGuard: ScreenShareGuard

    /// True until the panel has been placed for the current meeting, which is when the "Keep the
    /// panel on" setting applies. Afterwards it stays where the user put it.
    private var needsInitialPlacement = true
    private var isApplyingFrame = false
    /// The frame the panel has now is the compact strip's. It is not `model.isCompact`: that is the
    /// mode the person left the panel in, and the Ready and Done cards are drawn at the full panel's
    /// width even after a meeting that was a strip (see `PanelPlacement.layout`).
    private var frameIsCompact = false
    private var expandedHeight = Double(PanelPlacement.defaultSize.height)
    private var persistTask: Task<Void, Never>?
    /// The controller lives as long as the app, so its observer is never removed.
    private var screenObserver: NSObjectProtocol?

    /// Called when the panel appears or disappears.
    var onVisibilityChange: ((Bool) -> Void)?
    /// Called for every click inside the panel, so an unpinned popover can close as it does for a
    /// click anywhere else on screen.
    var onInteraction: (() -> Void)?
    /// Whether the panel may take the keyboard. Not while the screen recorder's picker is on
    /// screen: Escape would stop reaching it.
    var allowsKeyFocus: () -> Bool = { true }
    /// Ends a dictation into one of the panel's fields, and says whether there was one. Escape ends
    /// that before it does anything else: closing the card is not what the person meant.
    var stopDictation: () -> Bool = { false }
    /// Starts or stops dictation in the field that has the keyboard, and says whether there was one.
    var toggleDictationInFocusedField: () -> Bool = { false }

    init(
        content: some View,
        model: MeetingPanelModel,
        meetings: MeetingsViewModel,
        settings: SettingsStore,
        defaults: UserDefaults,
        shareGuard: ScreenShareGuard
    ) {
        self.model = model
        self.meetings = meetings
        self.settings = settings
        self.defaults = defaults
        self.shareGuard = shareGuard
        super.init()
        shareGuard.windowProvider = { [weak self] in self?.panel }

        panel.setContent(content)
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.handleEscape() ?? false }
        panel.onCommandKey = { [weak self] key in self?.handleCommandKey(key) ?? false }
        panel.onMouseDown = { [weak self] in self?.onInteraction?() }
        panel.onOptionReturn = { [weak self] in self?.handleOptionReturn() ?? false }

        model.onToggleCompact = { [weak self] in
            guard let self else { return }
            self.setCompact(!self.model.isCompact)
        }
        model.onHide = { [weak self] in self?.hidePanel() }
        model.onMoveToOtherDisplay = { [weak self] in self?.moveToOtherDisplay() }
        model.onGiveFocusBack = { [weak self] in self?.giveFocusBack() }
        model.onSubmitAsk = { [weak self] withScreenshot in self?.submitAsk(withScreenshot: withScreenshot) }
        // A turn later: SwiftUI's focus can change a moment before AppKit's first responder does.
        model.onAskFocusChange = { [weak self] in Task { self?.reportTyping() } }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        updateDisplayFacts()
        trackLayoutInputs()
    }

    /// The window number, so a screenshot taken for the assistant can leave the panel out of it.
    var windowNumber: Int { panel.windowNumber }

    // MARK: MeetingPanelPresenting

    var isPanelVisible: Bool { panel.isVisible }

    func showPanel() {
        guard !panel.isVisible else { return }
        updateDisplayFacts()
        applyFrame(initial: needsInitialPlacement)
        needsInitialPlacement = false

        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = animates ? 0 : 1
        panel.orderFrontRegardless()
        if animates {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        // The Ready card is where Return starts a recording, so it is the one time the panel
        // takes focus by itself. A meeting in progress is never interrupted this way.
        if meetings.phase == .idle, allowsKeyFocus() { panel.makeKey() }
        // What the Ready card's preflight says is looked at whenever the card is about to be seen.
        if meetings.phase.canStart { meetings.refreshPreflight() }
        meetings.panelWasShown()
        onVisibilityChange?(true)
    }

    func hidePanel() {
        guard panel.isVisible else { return }
        model.isShowingExposureDetails = false
        // The code on this card opens the answers, so it is not left on screen behind a hidden panel.
        model.isShowingRemoteDetails = false
        model.isAskingInCompact = false
        persistLayout()
        panel.orderOut(nil)
        onVisibilityChange?(false)
    }

    /// Typing a question does not change the panel's mode: in the compact strip the one-line field
    /// opens inside it and closes again when the question is sent or dropped, so the panel is the
    /// size it was before and nothing about the typing is remembered.
    func focusPanelForTyping() {
        model.wantsAskFocus = true
        if model.isCompact { model.isAskingInCompact = true }
        if allowsKeyFocus() { panel.makeKey() }
    }

    func phaseDidChange(_ phase: MeetingPhase) {
        if phase == .idle { needsInitialPlacement = true }
        if !phase.isLive { model.isAskingInCompact = false }
        // What the title's status measured belongs to the Ready card that showed it, not to the next.
        if phase.isLive || phase == .done { model.readyStatusHeight = 0 }
        guard panel.isVisible else { return }
        // Where the user left it before the size changes, since the new frame is worked out from
        // what is remembered.
        persistLayout()
        applyFrame(initial: false)
    }

    // MARK: Focus

    /// Returns keyboard focus to the app the user was working in. The panel never activates TaskBar,
    /// so the app that was frontmost still is; what has to change is which window is key. Ordering
    /// the panel out and straight back in, in the same turn of the run loop, makes the system
    /// choose that app's window again.
    private func giveFocusBack() {
        panel.makeFirstResponder(nil)
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func handleEscape() -> Bool {
        if stopDictation() { return true }
        // The exposure card closes first.
        if model.isShowingExposureDetails {
            model.isShowingExposureDetails = false
            return true
        }
        // On the Ready card, Escape closes it; on the Done card it closes it for good, which only the
        // view model does: hiding the panel is what ends that card.
        if meetings.phase.canStart {
            meetings.hidePanel()
            return true
        }
        // While typing a question, Escape gives focus back without sending, and closes the
        // compact strip's field.
        if panel.firstResponder is NSTextView {
            model.isAskingInCompact = false
            giveFocusBack()
            return true
        }
        return false
    }

    /// Option-Return in the question field sends it with a screenshot of the screen.
    private func handleOptionReturn() -> Bool {
        guard meetings.phase.isLive, model.isAsking else { return false }
        submitAsk(withScreenshot: true)
        return true
    }

    /// Sends the question typed in the panel's field and gives focus back to the app the person
    /// was in. Return alone sends the text; the camera toggle or Option-Return adds the screen.
    private func submitAsk(withScreenshot: Bool) {
        let text = model.askText.trimmingCharacters(in: .whitespacesAndNewlines)
        // A screenshot needs no words, but plain Return with nothing typed sends nothing.
        guard !text.isEmpty || withScreenshot else { return }
        meetings.ask(text, withScreenshot: withScreenshot || model.includesScreenshot)
        model.askText = ""
        model.includesScreenshot = false
        model.isAskingInCompact = false
        giveFocusBack()
    }

    private func handleCommandKey(_ key: String) -> Bool {
        // Only the Ready card's title takes dictation; the live panel's question field never does.
        if key == "d", toggleDictationInFocusedField() { return true }
        guard meetings.phase.isLive else { return false }
        switch key {
        case "c":
            guard meetings.currentCard?.text.isEmpty == false else { return false }
            meetings.copyCurrentAnswer()
        case ".":
            meetings.stopCurrentAnswer()
        case "[":
            meetings.selectPreviousCard()
        case "]":
            meetings.selectNextCard()
        default:
            return false
        }
        return true
    }

    // MARK: Mode and display

    private func setCompact(_ compact: Bool) {
        // The cards behind the exposure chip and the model name are drawn in the full panel only:
        // left open, they would be there again, out of nowhere, the next time it is expanded.
        if compact {
            model.isShowingExposureDetails = false
            model.isChoosingModelName = false
        }
        guard compact != model.isCompact, meetings.phase.isLive else {
            model.isCompact = compact
            return
        }
        // Remember the full height before the strip replaces it, so expanding returns to it.
        if !model.isCompact { expandedHeight = Double(panel.frame.height) }
        let displays = DisplayProbe.displays()
        // Described in the mode the frame is in now, then switched: each mode keeps its own width.
        guard var layout = PanelPlacement.layout(
            for: panel.frame, isCompact: model.isCompact, frameIsCompact: frameIsCompact, expandedHeight: expandedHeight,
            previous: storedLayouts()[PanelPlacement.configurationKey(for: displays)], displays: displays
        ) else {
            model.isCompact = compact
            return
        }
        layout.isCompact = compact
        model.isCompact = compact
        model.isAskingInCompact = false
        // The anchor is the top edge, so the panel grows or shrinks downward.
        setFrame(for: layout, displays: displays)
        persistLayout()
    }

    /// What the next "Move panel to other display" would move it to, for the menu.
    var nextDisplayName: String? {
        let displays = DisplayProbe.displays()
        guard displays.count > 1, let current = currentLayout(in: displays) else { return nil }
        let next = PanelPlacement.moved(current, toNextOf: displays)
        return displays.first { $0.id == next.anchor.displayID }?.name
    }

    /// Moves the panel to the next display, keeping its relative position.
    func moveToOtherDisplay() {
        let displays = DisplayProbe.displays()
        guard displays.count > 1, let current = currentLayout(in: displays) else { return }
        setFrame(for: PanelPlacement.moved(current, toNextOf: displays), displays: displays)
        updateDisplayFacts()
        persistLayout()
    }

    /// The layout the panel is in now, for moving it or remembering it. The mode is the person's;
    /// whether the frame is the strip is known from how it was last set, since a Ready or Done card
    /// is the width of the full panel even when the last meeting was a strip.
    private func currentLayout(in displays: [DisplayInfo]) -> PanelLayout? {
        PanelPlacement.layout(
            for: panel.frame,
            isCompact: model.isCompact,
            frameIsCompact: frameIsCompact,
            expandedHeight: expandedHeight,
            previous: storedLayouts()[PanelPlacement.configurationKey(for: displays)],
            displays: displays
        )
    }

    private func screensChanged() {
        updateDisplayFacts()
        // The saved position of the new set of displays, or the default for it; either way inside
        // a visible frame.
        if panel.isVisible { applyFrame(initial: false) }
    }

    /// What the header says about screen sharing, and whether there is another display to move to.
    private func updateDisplayFacts() {
        let facts = ScreenShareGuard.facts(panelFrame: panel.frame)
        model.displayName = facts.displayName
        model.exposure = facts.exposure
        model.canMoveToOtherDisplay = facts.canMoveToOtherDisplay
        // A share check describes the panel where it was.
        shareGuard.panelFrameDidChange(panel.frame)
    }

    // MARK: Frame

    /// Puts the panel where it belongs for the current display configuration and phase.
    private func applyFrame(initial: Bool) {
        let displays = DisplayProbe.displays()
        guard !displays.isEmpty else { return }
        let key = PanelPlacement.configurationKey(for: displays)
        let preferred = preferredDisplayID(in: displays)
        guard var layout = storedLayouts()[key]
            ?? PanelPlacement.defaultLayout(
                displays: displays, preferredDisplayID: preferred
            )
        else { return }

        if initial { layout.anchor.displayID = initialDisplayID(for: layout, in: displays) }
        expandedHeight = layout.expandedHeight
        model.isCompact = layout.isCompact
        setFrame(for: layout, displays: displays)
        updateDisplayFacts()
    }

    private func preferredDisplayID(in displays: [DisplayInfo]) -> String? {
        if case .display(let id) = settings.panelDisplayPreference, displays.contains(where: { $0.id == id }) {
            return id
        }
        return nil
    }

    /// Which display a new meeting's panel goes on, from "Keep the panel on".
    private func initialDisplayID(for layout: PanelLayout, in displays: [DisplayInfo]) -> String {
        switch settings.panelDisplayPreference {
        case .whereILeftIt:
            return layout.anchor.displayID
        case .automatic:
            return PanelPlacement.defaultDisplay(in: displays)?.id ?? layout.anchor.displayID
        case .display:
            return PanelPlacement.defaultDisplay(in: displays, preferredDisplayID: preferredDisplayID(in: displays))?.id
                ?? layout.anchor.displayID
        }
    }

    private func setFrame(for layout: PanelLayout, displays: [DisplayInfo]) {
        // The Ready and Done cards are a fixed height of their own, whatever mode the live panel is in.
        var shown = layout
        let cardHeight = currentCardHeight
        if !meetings.phase.isLive {
            shown.isCompact = false
            shown.expandedHeight = Double(cardHeight)
        }
        // How many lines the answer takes depends on the width the strip will have, which the frame
        // says whatever height it is given.
        guard let sized = PanelPlacement.frame(for: shown, displays: displays) else { return }
        let compactHeight = currentCompactHeight(width: sized.width)
        guard let frame = PanelPlacement.frame(for: shown, displays: displays, compactHeight: compactHeight) else { return }

        let compactLimits = shown.isCompact
        frameIsCompact = compactLimits
        panel.minSize = NSSize(
            width: compactLimits ? PanelPlacement.compactMinimumWidth : PanelPlacement.minimumSize.width,
            height: compactLimits ? compactHeight : (meetings.phase.isLive ? PanelPlacement.minimumSize.height : cardHeight)
        )
        panel.maxSize = NSSize(
            width: PanelPlacement.maximumSize.width,
            height: compactLimits ? compactHeight : (meetings.phase.isLive ? PanelPlacement.maximumSize.height : cardHeight)
        )
        isApplyingFrame = true
        panel.setFrame(frame, display: true)
        isApplyingFrame = false
    }

    // MARK: Compact height

    /// How tall the compact panel is for what it shows: one row before the first answer, two with
    /// one (three to six lines of it, as the text needs at `width`), and a line more while a
    /// question is typed into it. Leaves in the model the lines the answer row is to show, which the
    /// strip's own view reads, so the window and the text always agree on how much text there is room for.
    private func currentCompactHeight(width: CGFloat) -> CGFloat {
        let size = settings.panelTextSize.bodyPointSize
        let layout = CompactAnswerMeasure.layout(
            of: meetings.currentCard, cardCount: meetings.cards.count, pointSize: size, panelWidth: width
        )
        if model.compactAnswerLayout != layout { model.compactAnswerLayout = layout }
        return PanelPlacement.compactHeight(
            hasAnswer: meetings.currentCard != nil,
            isAsking: model.isAskingInCompact,
            hasNotice: meetings.compactNotice(settings: settings) != nil,
            bodyPointSize: size,
            answerLines: layout.lines
        )
    }

    /// Re-reads what decides the compact height whenever it changes, and re-arms itself: the
    /// observation fires once.
    private func trackLayoutInputs() {
        withObservationTracking {
            _ = meetings.currentCard != nil
            // The text of the answer, as it streams in: a longer answer takes more lines.
            _ = meetings.currentCard?.compactLine
            _ = meetings.currentCard?.state
            _ = meetings.cards.count
            _ = meetings.compactNotice(settings: settings) != nil
            _ = model.isAskingInCompact
            _ = model.isCompact
            _ = settings.panelTextSize
            _ = model.readyStatusHeight
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.compactContentDidChange()
                self?.readyContentDidChange()
                self?.trackLayoutInputs()
            }
        }
    }

    /// The Ready card has more or less to say under its title (dictation, a message, a rewrite to
    /// accept) than the window was sized for: the window follows, as it does for the preflight rows.
    private func readyContentDidChange() {
        guard panel.isVisible, meetings.phase == .idle || meetings.phase == .preparing else { return }
        guard abs(panel.frame.height - currentCardHeight) > 0.5 else { return }
        persistLayout()
        applyFrame(initial: false)
    }

    /// The height of the Ready or Done card for what it shows now.
    private var currentCardHeight: CGFloat {
        Self.cardHeight(
            for: meetings.phase, hasProblem: meetings.visibleStartProblem != nil,
            preflightHeight: CGFloat(meetings.preflightHeight + meetings.screenRowHeight),
            offersScreenRecording: meetings.offersScreenRecording,
            statusHeight: model.readyStatusHeight
        )
    }

    /// The compact strip grows or shrinks downward from its top edge, without being moved or its
    /// layout remembered.
    private func compactContentDidChange() {
        guard panel.isVisible, model.isCompact, meetings.phase.isLive else { return }
        let height = currentCompactHeight(width: panel.frame.width)
        guard abs(panel.frame.height - height) > 0.5 else { return }
        var frame = panel.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        if let display = PanelPlacement.display(containing: panel.frame, in: DisplayProbe.displays()) {
            frame = PanelPlacement.clamped(frame, into: display.visibleFrame)
        }
        panel.minSize.height = height
        panel.maxSize.height = height
        isApplyingFrame = true
        panel.setFrame(frame, display: true)
        isApplyingFrame = false
    }

    /// `preflightHeight` is what the Ready card's preflight rows need on top of its usual height,
    /// `offersScreenRecording` whether the screen row is drawn at all, and `statusHeight` what dictation
    /// or "Tidy up" says under the title, as the card measured it.
    static func cardHeight(
        for phase: MeetingPhase,
        hasProblem: Bool,
        preflightHeight: CGFloat = 0,
        offersScreenRecording: Bool = true,
        statusHeight: CGFloat = 0
    ) -> CGFloat {
        let ready = CGFloat(ReadyCardHeight.total(
            usual: Double(hasProblem ? readyWithProblemBaseHeight : readyBaseHeight),
            screenRow: AlsoRecordScreenRow.height,
            offersScreenRow: offersScreenRecording,
            extras: Double(preflightHeight),
            status: Double(statusHeight)
        ))
        switch phase {
        case .done: return doneHeight
        case .preparing: return ready + preparingStepHeight
        default: return ready
        }
    }

    // MARK: Typing

    /// Tells the meeting whether the person is typing in the Ask field, which is when the assistant
    /// does not answer by itself. Only a panel that is the key window with a text field being edited
    /// counts: focus the field once still holds after the person clicked into another app is not typing.
    private func reportTyping() {
        meetings.setTypingInAsk(panel.isKeyWindow && panel.firstResponder is NSTextView)
    }

    func windowDidBecomeKey(_ notification: Notification) { reportTyping() }

    func windowDidResignKey(_ notification: Notification) { reportTyping() }

    // MARK: Remembering

    func windowDidMove(_ notification: Notification) {
        schedulePersist()
    }

    /// A strip made wider or narrower has more or fewer lines of answer.
    func windowDidResize(_ notification: Notification) {
        guard !isApplyingFrame else { return }
        compactContentDidChange()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if meetings.phase.isLive, !model.isCompact { expandedHeight = Double(panel.frame.height) }
        schedulePersist()
    }

    private func schedulePersist() {
        guard !isApplyingFrame, panel.isVisible else { return }
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.persistLayout()
        }
        updateDisplayFacts()
    }

    private func persistLayout() {
        let displays = DisplayProbe.displays()
        guard panel.isVisible, !displays.isEmpty,
              let layout = PanelPlacement.layout(
                for: panel.frame,
                isCompact: model.isCompact,
                frameIsCompact: frameIsCompact,
                expandedHeight: expandedHeight,
                previous: storedLayouts()[PanelPlacement.configurationKey(for: displays)],
                displays: displays
              )
        else { return }
        var all = storedLayouts()
        all[PanelPlacement.configurationKey(for: displays)] = layout
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.layoutsKey) }
    }

    private func storedLayouts() -> [String: PanelLayout] {
        guard let data = defaults.data(forKey: Self.layoutsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: PanelLayout].self, from: data)) ?? [:]
    }
}

/// The connected displays, as the placement rules see them.
@MainActor
enum DisplayProbe {
    static func displays() -> [DisplayInfo] {
        let screens = NSScreen.screens
        return screens.enumerated().map { index, screen in
            let number = displayID(of: screen)
            return DisplayInfo(
                id: number.flatMap(uuid(of:)) ?? "display-\(number ?? CGDirectDisplayID(index))",
                name: screen.localizedName,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                isBuiltIn: number.map { CGDisplayIsBuiltin($0) != 0 } ?? false,
                // With separate Spaces for each display, every display has its own menu bar.
                hasMenuBar: NSScreen.screensHaveSeparateSpaces || index == 0
            )
        }
    }

    /// Any display shows the same picture as another one.
    static func isMirrored() -> Bool {
        NSScreen.screens.contains { screen in
            displayID(of: screen).map { CGDisplayIsInMirrorSet($0) != 0 } ?? false
        }
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func uuid(of displayID: CGDirectDisplayID) -> String? {
        guard let reference = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, reference) as String?
    }
}
