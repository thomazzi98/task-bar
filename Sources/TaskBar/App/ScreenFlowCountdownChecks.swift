import AppKit
import Foundation
import TaskBarCore

/// What `--screen-flow --countdown` checks of the countdown: that nothing is recording while a number
/// counts in the middle of the chosen display, that the number takes neither the keyboard nor the
/// stop icon's place, that Escape is held for those seconds and given back, that the number is gone
/// from the window server before the recorder starts, and that what is recorded is what came after.
///
/// It cannot look at the picture. A recording of the screen is private, so that the number is not in
/// it is shown by the order of things: the window server stops listing the window before the recorder
/// is asked to start, and the file is as long as what was recorded after the number and no longer.
extension ScreenFlowRun {
    /// Called with every phase change of a countdown run, to see what the window server lists the
    /// moment the recorder is about to start.
    func phaseChangedDuringCountdownRun(_ phase: ScreenRecordingPhase, screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem) {
        guard countdownStartedAt != nil, phase == .starting else { return }
        startingBeganAt = .now
        countdownWindowListedAtStart = countdownWindowNumber.map(RecordingCountdownController.isListedOnScreen)
        escapeHeldAtStart = escapeIsHeld
    }

    /// Starts the recording through the countdown. False when the countdown was given up, which is
    /// what `--cancel-countdown-at` asks for: nothing is left, and nothing starts later.
    func countdownBeforeStart(
        choice: CaptureChoice, screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, paths: AppPaths
    ) async throws -> Bool {
        let length = options.countdown
        print("\n== A countdown of \(length.label) before the recording ==")
        let keys = HotKeyManager()
        screen.holdsEscapeForCountdown = { [weak self, weak screen] holds in
            guard let self else { return }
            if holds {
                escapeIsHeld = keys.bind(.countdownCancel, to: .escape) { screen?.cancelCountdown() }
                note("Escape \(escapeIsHeld ? "taken as a hot key, which needs no permission" : "REFUSED as a hot key")")
            } else {
                keys.unbind(.countdownCancel)
                escapeIsHeld = false
                note("Escape given back")
            }
        }
        let windowFrame: CGRect? = { if case .window(let id) = choice.target { RecordingCountdownController.frame(ofWindow: id) } else { nil } }()
        let expected = RecordingCountdown.display(for: choice.target, windowFrame: windowFrame, in: CaptureCatalog.displays())
        let began = ContinuousClock.now
        countdownStartedAt = began
        screen.record(choice, countdown: length)
        check("the phase is counting down and nothing is recording yet", screen.phase == .countingDown)
        check("no stop icon is shown yet", !icon.isShown)
        check("the menu offers to cancel, and not to pause", ScreenRecordingLabels.menuItem(for: screen.phase, elapsed: 0).title == ScreenRecordingLabels.cancelMenuItem
            && ScreenRecordingLabels.pauseMenuItem(for: screen.phase) == nil)

        var seen: [Int] = []
        var checkedWindow = false
        var windowWasListed = false
        var windowIsCentred = false
        var neverTookTheKeyboard = true
        var escapeWasHeld = false
        var cancelled = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(Double(length.rawValue) + 10))
        while screen.phase == .countingDown {
            guard ContinuousClock.now < deadline else { throw ScreenFlowError("timed out waiting for the countdown to end") }
            if let remaining = screen.countdownRemaining, seen.last != remaining {
                seen.append(remaining)
                note("the number shows \(remaining)")
                if countdownWindowNumber == nil { countdownWindowNumber = screen.countdownWindow.windowNumber }
            }
            if !checkedWindow, seen.count == 1, ContinuousClock.now - began > .milliseconds(400) {
                checkedWindow = true
                windowWasListed = countdownWindowNumber.map(RecordingCountdownController.isListedOnScreen) ?? false
                if let frame = screen.countdownWindow.captureFrame, let expected {
                    windowIsCentred = abs(frame.midX - expected.frame.midX) < 2 && abs(frame.midY - expected.frame.midY) < 2
                    print("number:            \(Int(frame.width)) x \(Int(frame.height)) points at \(Int(frame.midX)),\(Int(frame.midY)); the display it was asked for is \(expected.name), centred at \(Int(expected.frame.midX)),\(Int(expected.frame.midY))")
                }
            }
            if screen.countdownWindow.isKey { neverTookTheKeyboard = false }
            if escapeIsHeld { escapeWasHeld = true }
            if let cancelAt = options.cancelsCountdownAt, !cancelled, ContinuousClock.now - began >= .seconds(cancelAt) {
                cancelled = true
                note("Escape: giving the countdown up")
                screen.cancelCountdown()
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        check("the number was in a window the window server lists on a display", windowWasListed || cancelled && !checkedWindow)
        check("it sits in the middle of the display that is recorded", windowIsCentred || cancelled && !checkedWindow)
        check("it never took the keyboard", neverTookTheKeyboard)
        check("Escape was held while it counted", escapeWasHeld)

        if cancelled {
            try await checkCancelledCountdown(screen: screen, icon: icon, paths: paths, length: length)
            return false
        }
        check("the numbers were \(length.steps.map(String.init).joined(separator: ", "))", seen == length.steps)
        let waited = (startingBeganAt ?? .now) - began
        let seconds = Double(waited.components.seconds) + Double(waited.components.attoseconds) / 1e18
        print("countdown:         \(String(format: "%.2f", seconds)) s from the choice to the recorder being asked to start (\(length.rawValue) s of numbers and \(RecordingCountdown.settleSeconds) s for the window server)")
        check("the recorder was asked to start after the numbers and the pause, and not before",
              seconds >= Double(length.rawValue) + RecordingCountdown.settleSeconds - 0.05 && seconds < Double(length.rawValue) + 1.0)
        check("the window server no longer listed the number when the recorder was asked to start", countdownWindowListedAtStart == false)
        check("Escape was already given back", escapeHeldAtStart == false)
        check("the number's window is gone", !screen.countdownWindow.isShown)
        return true
    }

    /// Nothing is left of a countdown that was given up, and nothing starts after it: the task that
    /// was counting is not allowed to start a recording the person cancelled.
    private func checkCancelledCountdown(
        screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, paths: AppPaths, length: RecordingCountdown
    ) async throws {
        check("the phase is idle at once", screen.phase == .idle)
        let number = countdownWindowNumber
        try await wait("the window server to let go of the number", timeout: .seconds(3), until: {
            number.map { !RecordingCountdownController.isListedOnScreen($0) } ?? true
        })
        check("the number is gone from the display", !screen.countdownWindow.isShown && (number.map { !RecordingCountdownController.isListedOnScreen($0) } ?? true))
        check("Escape was given back", !escapeIsHeld)
        check("no stop icon appeared", !icon.isShown)
        // The rest of the time the countdown would have run, and a moment more.
        try await Task.sleep(for: .seconds(Double(length.rawValue) - (options.cancelsCountdownAt ?? 0) + 1.0))
        let left = (try? FileManager.default.contentsOfDirectory(atPath: paths.recordingsDirectory.path)) ?? []
        check("nothing started afterwards: idle, no icon, no file", screen.phase == .idle && !icon.isShown && left.isEmpty)
        check("nothing is kept or said: no result, no problem, no banner, no Finder window",
              screen.lastOutcome == nil && screen.problem == nil && banners.isEmpty)
    }

    /// The file is as long as what was recorded after the number, and not the countdown as well.
    func checkCountdownResult(_ outcome: ScreenRecordingOutcome, fileSeconds: TimeInterval?) {
        let after = options.seconds + 1.5
        print("recorded:          \(String(format: "%.2f", outcome.duration)) s, with \(String(format: "%.1f", options.seconds)) s asked for after the numbers and \(options.countdown.rawValue) s of numbers before")
        check("the recording is as long as what came after the number, not the countdown as well",
              outcome.duration > 0.5 && outcome.duration < after)
        if let fileSeconds {
            check("the file is no longer than that either", fileSeconds < after && abs(fileSeconds - outcome.duration) < 0.4)
        }
    }
}
