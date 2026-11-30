import Observation
import SwiftUI
import TaskBarCore

/// The lines the live panel says once and then never again: how sharing the screen shows the panel,
/// and what the letters on the keys mean. Each is shown on the first recording that can use it and
/// remembered in the preferences once the panel has drawn it, so a person who dismissed it is not
/// told twice, and one the strip had no room for is told on the next recording (`OneTimeHints`).
@MainActor
@Observable
final class MeetingHintsModel {
    private var hints = OneTimeHints()

    @ObservationIgnored private var defaults = UserDefaults.standard

    var showsShareHint: Bool { hints.visible.contains(.sharing) }
    var showsKeysHint: Bool { hints.visible.contains(.keys) }

    /// What the preferences remember, written under the keys the app has always used.
    private static func key(for hint: OneTimeHints.Hint) -> String {
        switch hint {
        case .sharing: "meetingShareHintSeen"
        case .keys: "meetingKeysHintSeen"
        }
    }

    func configure(defaults: UserDefaults) {
        self.defaults = defaults
        hints = OneTimeHints(seen: Set(OneTimeHints.Hint.allCases.filter { defaults.bool(forKey: Self.key(for: $0)) }))
    }

    /// A recording has started. The share hint is for the first one on a single display, which is
    /// where sharing the whole screen shows the panel without another display to put it on.
    func recordingDidStart(displayCount: Int) {
        hints.recordingDidStart(displayCount: displayCount)
    }

    /// The panel drew the line for `hint`: from now on it is seen.
    func didDisplay(_ hint: OneTimeHints.Hint) {
        if hints.didDisplay(hint) { defaults.set(true, forKey: Self.key(for: hint)) }
    }

    func dismissShareHint() { dismiss(.sharing) }
    func dismissKeysHint() { dismiss(.keys) }

    private func dismiss(_ hint: OneTimeHints.Hint) {
        if hints.dismiss(hint) { defaults.set(true, forKey: Self.key(for: hint)) }
    }

    /// Fills the model without touching the preferences. Used only by the snapshot renderer.
    func applyPreview(share: Bool, keys: Bool) {
        var preview = OneTimeHints()
        preview.recordingDidStart(displayCount: 1)
        if !share { preview.dismiss(.sharing) }
        if !keys { preview.dismiss(.keys) }
        hints = preview
    }
}

/// One line the live panel shows above the answer, with what can be done about it.
struct PanelNotice: Identifiable {
    enum Tone { case amber, neutral }

    struct Action: Identifiable {
        var id: String { title }
        var title: String
        var symbol: String?
        /// Shown but not pressable, such as a restart that is still going on.
        var isDisabled = false
        /// What pressing it does, for its tooltip.
        var help: String?
        var run: () -> Void
    }

    var id: String
    var text: String
    var symbol = "exclamationmark.triangle.fill"
    var tone = Tone.amber
    /// A quieter second line, such as what a sound check heard.
    var detail: String?
    var showsProgress = false
    var actions: [Action] = []
    var onDismiss: (() -> Void)?
    /// Called when the panel draws the notice, for the lines said once to be marked as seen.
    var onDisplay: (() -> Void)?
}

extension MeetingsViewModel {
    /// What the live panel has to say, most urgent first: a side that is not being recorded, the
    /// assistant being unavailable, then the one-time lines. The full panel shows all of them and the
    /// compact strip the first.
    func panelNotices(settings: SettingsStore) -> [PanelNotice] {
        guard phase.isLive else { return [] }
        var notices: [PanelNotice] = []

        // Nothing is being recorded, and the person was not there when it stopped: first of all.
        if phase == .paused, let slept = longSleepDuration {
            notices.append(PanelNotice(
                id: "slept", text: SleepWakePolicy.pausedNotice(asleepFor: slept), symbol: "moon.zzz.fill",
                actions: [
                    .init(title: "Resume", symbol: "play.fill") { [weak self] in self?.togglePause() },
                    .init(title: MeetingLabels.stop(summarizes: settings.summarizesOnStop), symbol: "stop.fill") { [weak self] in
                        self?.stopRecording()
                    }
                ]
            ))
        }

        // Pausing the meeting does not pause the other recording, and nothing else on the panel
        // says that it is still running.
        if phase == .paused, screenRecordingIsRunning() {
            notices.append(PanelNotice(
                id: "screen-while-paused", text: MeetingLabels.pausedWhileRecordingTheScreen,
                symbol: "record.circle", tone: .neutral
            ))
        }

        if screenRecordingStoppedForSleep {
            notices.append(PanelNotice(
                id: "screen-slept", text: MeetingLabels.screenRecordingStoppedForSleep, symbol: "moon.zzz.fill", tone: .neutral,
                onDismiss: { [weak self] in self?.dismissScreenRecordingSleepNotice() }
            ))
        }

        if let notice = sourceNotice {
            notices.append(PanelNotice(id: "source", text: notice, actions: sourceNoticeActions))
        }

        switch otherSide {
        case .silent:
            notices.append(otherSideSilentNotice)
        case .waiting:
            notices.append(PanelNotice(id: "waiting", text: OtherSideStatus.waitingText, symbol: "ellipsis.circle", tone: .neutral))
        case .heard:
            break
        }

        if let suggested = languageSuggestion {
            notices.append(PanelNotice(
                id: "language",
                text: LanguageSuspicion.question(current: language, suggested: suggested),
                symbol: "globe", tone: .neutral,
                actions: [.init(title: "Switch to \(LanguageSuspicion.plainName(suggested))", symbol: nil) { [weak self] in
                    self?.acceptLanguageSuggestion()
                }],
                onDismiss: { [weak self] in self?.dismissLanguageSuggestion() }
            ))
        }

        if let notice = assistantNotice, assistantUnavailableReason == nil {
            var actions: [PanelNotice.Action] = []
            if notice == MeetingSession.notSignedInMessage {
                actions.append(.init(title: "Copy command", symbol: "doc.on.doc") { [weak self] in self?.copySignInCommand() })
            }
            actions.append(.init(title: "Retry", symbol: "arrow.clockwise") { [weak self] in self?.retryAssistant() })
            notices.append(PanelNotice(id: "assistant", text: notice, actions: actions))
        }

        if hints.showsShareHint {
            notices.append(PanelNotice(
                id: "share",
                text: PanelHint.oneDisplay(hideShortcut: settings.meetingPanelShortcut?.display),
                symbol: "display", tone: .neutral,
                onDismiss: { [weak self] in self?.hints.dismissShareHint() },
                onDisplay: { [weak self] in self?.hints.didDisplay(.sharing) }
            ))
        }
        if hints.showsKeysHint {
            let shown = [MeetingShortcut.answer, .say, .screen, .recap].compactMap { settings.shortcut(for: $0)?.display }
            if let text = PanelHint.keys(modifiers: PanelHint.commonModifiers(of: shown)) {
                notices.append(PanelNotice(
                    id: "keys", text: text, symbol: "keyboard", tone: .neutral,
                    onDismiss: { [weak self] in self?.hints.dismissKeysHint() },
                    onDisplay: { [weak self] in self?.hints.didDisplay(.keys) }
                ))
            }
        }
        if let hint = preflight.speakersHint {
            notices.append(PanelNotice(
                id: "speakers", text: hint, symbol: "speaker.wave.2.fill", tone: .neutral,
                onDismiss: { [weak self] in self?.preflight.dismissSpeakersHint() }
            ))
        }
        return notices
    }

    /// The one line the compact strip has room for: the most urgent notice, leaving out the plain
    /// "waiting" line, which the strip says in its answer row instead of growing for it.
    func compactNotice(settings: SettingsStore) -> PanelNotice? {
        panelNotices(settings: settings).first { $0.id != "waiting" }
    }

    /// The other side has been silent for a minute: said in words, with the two things that help.
    private var otherSideSilentNotice: PanelNotice {
        var detail: String?
        if let verdict = preflight.latestVerdict {
            detail = verdict.isHeard
                ? "Heard this Mac's audio, so capture works. The call may be playing somewhere TaskBar cannot hear."
                : [verdict.title, verdict.advice].compactMap { $0 }.joined(separator: " ")
        }
        var actions: [PanelNotice.Action] = []
        if offersSoundCheckDuringMeeting {
            actions.append(.init(title: "Sound check", symbol: "speaker.wave.2", help: PreflightAction.soundCheck.help) { [weak self] in
                self?.runSoundCheck()
            })
        }
        actions.append(.init(title: "Open Privacy Settings", symbol: "gearshape") {
            Opener.openSystemSettings(pane: PrivacyPane.systemAudio)
        })
        return PanelNotice(
            id: "silent", text: OtherSideStatus.silentText, detail: detail,
            showsProgress: preflight.isCheckingSound, actions: actions
        )
    }

    /// What to offer for a side that stopped: the microphone is started again, and so is the Mac's
    /// audio, which is how a permission granted since is picked up without stopping the meeting.
    private var sourceNoticeActions: [PanelNotice.Action] {
        sourceProblems.reasons.keys.sorted { $0.rawValue < $1.rawValue }.map { speaker in
            let isRestarting = restartingSources.contains(speaker)
            let title = isRestarting ? "Restarting…" : speaker == .me ? "Restart microphone" : "Try again"
            return PanelNotice.Action(title: title, symbol: "arrow.clockwise", isDisabled: isRestarting) { [weak self] in
                self?.restartSource(speaker)
            }
        }
    }

    func retryAssistant() {
        guard let session, phase.isLive else { return }
        Task { await session.restartAssistant() }
    }

    func restartSource(_ speaker: MeetingSpeaker) {
        // A second press while the first is still starting the source would stop what the first
        // opened, so it is ignored, and the button says why.
        guard let session, phase.isLive, !restartingSources.contains(speaker) else { return }
        restartingSources.insert(speaker)
        Task {
            await session.restartSource(speaker)
            restartingSources.remove(speaker)
        }
    }
}
