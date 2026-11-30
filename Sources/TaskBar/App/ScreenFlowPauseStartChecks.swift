import Foundation
import TaskBarCore

/// What `--screen-flow --pause-during-start` and `--close-while-paused` check: a pause asked for while the
/// recorder is still starting is kept and the recording begins paused, a resume takes it back, and a
/// recording that ends by itself while paused leaves "Paused" the moment it starts finishing its file.
extension ScreenFlowRun {
    /// Two recordings. In the first a pause and then a resume arrive while it starts, and it records. In
    /// the second the pause is kept: the recording begins paused with the icon, the time and the menu
    /// saying so, and what is recorded after the resume is all the file holds.
    func pauseDuringStartFlow(
        choice: CaptureChoice, screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, paths: AppPaths
    ) async throws {
        print("\n== A pause asked for while the recorder starts ==")
        screen.record(choice)
        check("the recorder is starting", screen.phase == .starting)
        screen.pause()
        check("the pause is kept, not dropped: the phase waits for the start, and the toggle sees a pause",
              screen.phase == .starting && screen.isPaused)
        screen.togglePause()
        check("a resume while it starts takes the pause back", screen.phase == .starting && !screen.isPaused)
        try await wait("the start to finish", timeout: .seconds(30), until: { screen.phase != .starting })
        check("it records, and is not paused", screen.phase == .recording && !screen.isPaused)
        screen.toggle()
        try await wait("the file to be finished", timeout: .seconds(60), until: { screen.phase == .idle })
        try? FileManager.default.removeItem(at: paths.recordingsDirectory)
        screen.dismissOutcome()
        banners = []
        phases = []

        screen.record(choice)
        check("the second recorder is starting", screen.phase == .starting)
        screen.pause()
        screen.pause()
        check("a second Pause while it starts changes nothing", screen.phase == .starting && screen.isPaused)
        try await wait("the start to finish", timeout: .seconds(30), until: { screen.phase != .starting })
        check("it began paused", screen.phase == .paused && screen.isPaused)
        // The icon's window is placed a moment after it is made.
        try await Task.sleep(for: .milliseconds(500))
        check("the stop icon shows the paused shape and is a template", icon.symbolName == "pause.circle" && icon.isTemplateImage)
        check("a right click offers Resume", icon.menuEntries.first?.title == "Resume Screen Recording")

        let first = screen.elapsed()
        try await Task.sleep(for: .seconds(1.2))
        let second = screen.elapsed()
        print("recorded time:     \(String(format: "%.3f", first)) s then \(String(format: "%.3f", second)) s 1.2 s later, paused from the first moment")
        check("nothing was recorded while it began paused", first < 0.1 && second < 0.1 && abs(second - first) < 0.05)

        let resumedAt = ContinuousClock.now
        note("resuming from the menu")
        icon.makeMenu()?.performActionForItem(at: 0)
        check("the phase is recording at once", screen.phase == .recording && !screen.isPaused)
        try await Task.sleep(for: .seconds(options.seconds))
        note("clicking the stop icon")
        icon.performClick()
        let elapsedSince = ContinuousClock.now - resumedAt
        let wall = Double(elapsedSince.components.seconds) + Double(elapsedSince.components.attoseconds) / 1e18
        try await wait("the file to be finished", timeout: .seconds(60), until: { screen.phase == .idle })

        guard let outcome = screen.lastOutcome else { throw ScreenFlowError("no result was kept") }
        let file = try describe(outcome)
        var fileSeconds: TimeInterval?
        if let file { fileSeconds = try? await MovieAnalysis.facts(of: file).seconds }
        print("                   resumed to stopped: \(String(format: "%.2f", wall)) s; the result holds \(String(format: "%.2f", outcome.duration)) s, the file \(fileSeconds.map { String(format: "%.2f", $0) } ?? "unknown") s")
        check("the recording holds what came after the resume and nothing of the pause",
              outcome.duration > wall - 0.6 && outcome.duration < wall + 0.4)
        if let fileSeconds { check("the file is as long as what was recorded", abs(fileSeconds - outcome.duration) < 0.4) }
        check("a pause over before the first picture is not one of the file's, so nothing is said of pauses",
              outcome.pauseCount == 0 && outcome.pauses.isEmpty && outcome.pauseSentence == nil)
        check("it ended as the person's stop, with no banner", !outcome.endedByItself && surprisingBanners.isEmpty)
        if let file { try await inspect(file) }
    }

    /// The recording ended by itself while paused: the phase went to finishing the moment the recorder began
    /// to finish the file, so the icon and the card stopped offering a Resume that does nothing, and the
    /// pause it ended in is not one of the file's.
    func checkClosedWhilePaused(_ outcome: ScreenRecordingOutcome, file: URL?) {
        let afterPause = phases.lastIndex(of: .paused).map { Array(phases[($0 + 1)...]) } ?? []
        print("phases:            \(phases.map { "\($0)" }.joined(separator: " > "))")
        check("it left paused for finishing, and from there for idle: never straight from paused to idle",
              afterPause == [.finishing, .idle])
        check("it ended in a pause, which is not one of the file's: no count, no sentence",
              outcome.pauseCount == 0 && outcome.pauses.isEmpty && outcome.pauseSentence == nil)
        check("the file ends where the pause began: as long as what was recorded before it",
              outcome.duration > 0.5 && outcome.duration < (options.pausesAt ?? 0) + 1.2)
    }
}
