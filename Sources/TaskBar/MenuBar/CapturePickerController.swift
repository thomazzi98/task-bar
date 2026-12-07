import AppKit
import TaskBarCore

/// Shows the overlay where the person chooses a display, a window or a region to record, and hands
/// back what they chose.
///
/// One borderless window per display, all sharing one `CaptureSelection` through a model; this class
/// builds them, translates keys into the selection's commands and takes them down again. The rules
/// are all in `CaptureSelection`. Nothing here polls: what is on screen is read once, when the picker
/// opens.
@MainActor
final class CapturePickerController {
    struct Request {
        /// What the picker kept from its last opening.
        var memory: CaptureSelection.Memory
        /// Whether the microphone starts switched on.
        var capturesMicrophone: Bool
        var capturesSystemAudio: Bool
        /// A quiet line under the buttons, such as where the recording will be saved.
        var note: String?

        init(
            memory: CaptureSelection.Memory = CaptureSelection.Memory(),
            capturesMicrophone: Bool = true,
            capturesSystemAudio: Bool = true,
            note: String? = nil
        ) {
            self.memory = memory
            self.capturesMicrophone = capturesMicrophone
            self.capturesSystemAudio = capturesSystemAudio
            self.note = note
        }
    }

    typealias Completion = @MainActor (CaptureChoice?, CaptureSelection.Memory) -> Void

    private struct Session {
        let model: CapturePickerModel
        let windows: [CapturePickerWindow]
        let views: [CapturePickerOverlayView]
        let completion: Completion
        let observers: [Observer]
    }

    private struct Observer {
        let center: NotificationCenter
        let token: NSObjectProtocol
    }

    private var session: Session?

    /// How long after opening another application becoming active is taken as part of opening.
    private nonisolated static let activationGrace = Duration.milliseconds(800)


    /// A picker is on screen.
    var isPresented: Bool { session != nil }

    /// The frames of the overlay windows on screen, in AppKit's screen coordinates, one per display.
    var overlayFrames: [CGRect] { session?.windows.map(\.frame) ?? [] }

    /// Opens the picker on every display. `completion` is called once, with what was chosen or nil,
    /// and the memory to keep, after the overlay is gone. If the picker is already open nothing
    /// happens and `completion` is not called: the result is `false`.
    @discardableResult
    func present(_ request: Request, completion: @escaping Completion) -> Bool {
        guard session == nil else { return false }

        let candidates = CaptureCatalog.candidates()
        guard !candidates.displays.isEmpty else {
            // Nothing to cover. Said on the next turn, so that a caller that records its state
            // after this call returns finds it in order.
            Task { @MainActor in completion(nil, request.memory) }
            return true
        }

        let selection = CaptureSelection(
            candidates: candidates,
            memory: request.memory,
            pointer: CaptureCatalog.pointer(),
            capturesMicrophone: request.capturesMicrophone,
            capturesSystemAudio: request.capturesSystemAudio
        )
        let model = CapturePickerModel(selection: selection, note: request.note)

        let screens = NSScreen.screens
        var windows: [CapturePickerWindow] = []
        var views: [CapturePickerOverlayView] = []
        var keyWindow: CapturePickerWindow?
        for display in candidates.displays {
            guard let screen = screens.first(where: { DisplayProbe.displayID(of: $0) == display.id }) else { continue }
            let window = CapturePickerWindow(frame: screen.frame)
            let view = CapturePickerOverlayView(display: display, model: model)
            window.contentView = view
            window.onKeyDown = { [weak self] event in self?.handleKey(event) ?? false }
            if display.id == selection.hoveredDisplayID {
                // The display under the pointer holds the bar, above the Dock where the Dock shows.
                view.installBar(CapturePickerBarHost.make(model: model), bottomInset: screen.visibleFrame.minY - screen.frame.minY)
                keyWindow = window
            }
            windows.append(window)
            views.append(view)
        }

        model.onChange = { [weak self] in self?.redraw() }
        model.onReaction = { [weak self] reaction in self?.finish(with: reaction) }

        session = Session(
            model: model, windows: windows, views: views, completion: completion,
            observers: observers(displays: candidates.displays, openedAt: ContinuousClock.now)
        )
        for window in windows { window.orderFrontRegardless() }
        // The display under the pointer takes the keyboard, without activating the application, and
        // its view is where a key goes: before the first click, a key that nobody answers beeps.
        if let first = keyWindow ?? windows.first {
            first.makeKey()
            if let view = views.first(where: { $0.window === first }) { first.makeFirstResponder(view) }
        }
        Log.app.debug("Capture picker shown on \(windows.count, privacy: .public) displays")
        return true
    }

    /// Closes the picker as if the person had pressed Escape.
    func cancel() {
        finish(with: .cancelled)
    }

    private func redraw() {
        for view in session?.views ?? [] { view.refresh() }
    }

    // MARK: Ending

    private func finish(with reaction: CaptureSelection.Reaction) {
        guard let session else { return }
        self.session = nil
        for observer in session.observers { observer.center.removeObserver(observer.token) }
        // Gone before anyone is told.
        for window in session.windows { window.orderOut(nil) }
        session.model.onChange = {}
        session.model.onReaction = { _ in }

        let choice: CaptureChoice?
        switch reaction {
        case .chosen(let chosen): choice = chosen
        case .cancelled, .none: choice = nil
        }
        let memory = session.model.selection.memory
        Log.app.debug("Capture picker closed, \(choice == nil ? "cancelled" : "chosen", privacy: .public)")
        // A window cannot be released from inside the event that is closing it, and the key press or
        // click that ended the picker is still being delivered. The completion runs after that.
        Task { @MainActor in
            withExtendedLifetime(session.windows) { session.completion(choice, memory) }
        }
    }

    /// What ends the picker without the person asking: the displays really changing under it, which
    /// makes what it offers wrong, another desktop coming up, or another application being switched
    /// to, after which Escape would no longer reach the overlay while a click on it still records.
    ///
    /// The last two are what happens as the popover or a menu that opened the picker goes away, and
    /// the application the person was in comes back: for a moment after opening they are part of
    /// opening, and the picker takes the keyboard back instead of closing.
    private func observers(displays: [CaptureDisplay], openedAt: ContinuousClock.Instant) -> [Observer] {
        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // The system also reports this when a display wakes or a profile changes, with the
            // displays where they were: that is not a reason to throw the person's choice away.
            MainActor.assumeIsolated {
                if CaptureSelection.displaysDiffer(displays, CaptureCatalog.displays()) { self?.cancel() }
            }
        }
        let spaces = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.leaveUnlessOpening(openedAt: openedAt) }
        }
        let applications = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard activated?.processIdentifier != getpid() else { return }
            MainActor.assumeIsolated { self?.leaveUnlessOpening(openedAt: openedAt) }
        }
        // A window of ours losing the keyboard to something that is going away: it is taken back one
        // turn later, if none of the overlay's windows has it by then.
        let resigned = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? CapturePickerWindow
            MainActor.assumeIsolated {
                guard window != nil else { return }
                Task { @MainActor in self?.reassertKeyIfLost() }
            }
        }
        return [
            Observer(center: NotificationCenter.default, token: screens),
            Observer(center: NSWorkspace.shared.notificationCenter, token: spaces),
            Observer(center: NSWorkspace.shared.notificationCenter, token: applications),
            Observer(center: NotificationCenter.default, token: resigned)
        ]
    }

    /// Another desktop or application came up: the picker closes, unless it has only just opened, in
    /// which case it was the picker's own opening that moved things, and the keyboard is taken back.
    private func leaveUnlessOpening(openedAt: ContinuousClock.Instant) {
        guard session != nil else { return }
        if ContinuousClock.now - openedAt > Self.activationGrace {
            cancel()
        } else {
            reassertKeyIfLost()
        }
    }

    /// Gives the keyboard back to the overlay under the pointer, if none of its windows has it.
    private func reassertKeyIfLost() {
        guard let session, !session.windows.contains(where: { $0.isKeyWindow }) else { return }
        let pointer = NSEvent.mouseLocation
        let target = session.windows.first { $0.frame.contains(pointer) } ?? session.windows.first
        target?.makeKey()
        if let target, let view = session.views.first(where: { $0.window === target }) { target.makeFirstResponder(view) }
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let command = Self.command(for: event) else { return false }
        // A key still held from before the picker opened (Return, on the button that opened it) must
        // not act, and a held key repeats only where that is wanted: the arrows.
        if event.isARepeat, !command.repeatsWhenHeld { return true }
        session?.model.perform(command)
        return true
    }

    /// The command a key press stands for: Escape, Return, `1` `2` `3`, Tab, `M` and `S` for the two
    /// sounds, and the arrow keys with or without Shift. Anything with Command, Control or Option
    /// is not ours.
    static func command(for event: NSEvent) -> CaptureSelection.Command? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        let isShifted = flags.contains(.shift)
        switch event.keyCode {
        case 53: return .cancel
        case 36, 76: return .confirm
        case 48: return .cycleMode(forward: !isShifted)
        case 123: return .nudge(dx: -1, dy: 0, isLarge: isShifted)
        case 124: return .nudge(dx: 1, dy: 0, isLarge: isShifted)
        case 126: return .nudge(dx: 0, dy: -1, isLarge: isShifted)
        case 125: return .nudge(dx: 0, dy: 1, isLarge: isShifted)
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "1": return .selectMode(.display)
        case "2": return .selectMode(.window)
        case "3": return .selectMode(.region)
        case "m": return .toggleMicrophone
        case "s": return .toggleSystemAudio
        default: return nil
        }
    }
}
