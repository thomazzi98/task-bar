import Foundation
import TaskBarCore

/// What `--screen-flow --pause-at` checks of pausing: that the interface follows at once, that the
/// recorded time stands still while it lasts, that the icon says so without turning red, and that
/// what the result and the file say of the pause is what was done.
extension ScreenFlowRun {
    /// Runs from the moment the recording started until the pause is over: waits `pausesAt`, pauses
    /// from the menu a right click on the stop icon opens (the real menu item, not the model), looks at
    /// everything that should have changed, waits `pauseFor`, resumes from the same menu, and waits for
    /// the rest of `seconds`. With `stopsWhilePaused` it returns while still paused, for the caller to
    /// stop with a left click on the icon.
    func pausedStretch(
        screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, meetings: MeetingsViewModel? = nil
    ) async throws {
        let at = options.pausesAt ?? 0
        print("\n== Paused for \(String(format: "%.1f", options.pauseFor)) s, \(String(format: "%.1f", at)) s in ==")
        try await Task.sleep(for: .seconds(at))

        let before = icon.menuEntries
        check("a right click on the stop icon offers Pause and Stop while it records",
              before.map(\.action) == [.pauseOrResume, .stop] && before.first?.title == "Pause Screen Recording")
        check("the stop icon is the stop symbol", icon.symbolName == "stop.circle")

        let beforePause = screen.elapsed()
        recordedBeforePause = beforePause
        note("pausing from the menu the right click opens")
        icon.makeMenu()?.performActionForItem(at: 0)
        check("the phase is paused at once", screen.phase == .paused && screen.isPaused)
        // What a card that has not redrawn yet could send: it changes nothing.
        screen.pause()
        check("a second Pause while paused changes nothing", screen.phase == .paused)
        check("the icon changed shape and is still a template", icon.symbolName == "pause.circle" && icon.isTemplateImage)
        check("its tooltip and its label say Paused", icon.toolTip?.contains("Paused") == true && icon.accessibilityLabel?.contains("Paused") == true)
        check("the stop control is still enabled: a left click stops", icon.phase.stopControlIsEnabled)
        if let meetings {
            check("pausing the video did not pause the meeting", meetings.phase == .recording)
            check("the card says the meeting keeps recording",
                  ScreenRecordingLabels.pauseButtonHelp(for: .paused, belongsToMeeting: true).contains("The meeting keeps recording"))
        }
        let paused = icon.menuEntries
        check("a right click now offers Resume and Stop", paused.map(\.action) == [.pauseOrResume, .stop] && paused.first?.title == "Resume Screen Recording")
        check("the card's pause button says what it does for a recording on its own",
              !ScreenRecordingLabels.pauseButtonHelp(for: .paused, belongsToMeeting: false).contains("meeting"))

        try await Task.sleep(for: .milliseconds(250))
        let first = (screen.elapsed(), screen.timerText())
        try await Task.sleep(for: .seconds(max(options.pauseFor - 0.5, 0.3)))
        let second = (screen.elapsed(), screen.timerText())
        print("recorded time:     \(String(format: "%.3f", first.0)) s (\(first.1)) then \(String(format: "%.3f", second.0)) s (\(second.1)) \(String(format: "%.2f", options.pauseFor - 0.5)) s later, while paused")
        check("the recorded time stands still while paused", abs(second.0 - first.0) < 0.05 && first.1 == second.1)
        check("what was recorded before the pause is what it shows", abs(first.0 - beforePause) < 0.3)

        if options.stopsWhilePaused || options.closesWhilePaused { return }

        try await Task.sleep(for: .seconds(0.25))
        note("resuming from the menu")
        icon.makeMenu()?.performActionForItem(at: 0)
        check("the phase is recording again at once", screen.phase == .recording && !screen.isPaused)
        check("the icon is the stop symbol again", icon.symbolName == "stop.circle")
        try await Task.sleep(for: .milliseconds(600))
        let resumed = screen.elapsed()
        print("recorded time:     \(String(format: "%.3f", resumed)) s 0.6 s after resuming")
        check("the recorded time goes on from where it stood", resumed > second.0 + 0.4 && resumed < second.0 + 1.0)

        if let meetings {
            // The other way round: pausing the meeting leaves the video alone.
            note("pausing the meeting only")
            meetings.togglePause()
            try await Task.sleep(for: .milliseconds(700))
            check("pausing the meeting did not pause the video", meetings.phase == .paused && screen.phase == .recording)
            meetings.togglePause()
            try await wait("the meeting to be recording again", until: { meetings.phase == .recording })
        }
        let rest = options.seconds - at - options.pauseFor - 0.85 - (meetings == nil ? 0 : 0.9)
        if rest > 0 { try await Task.sleep(for: .seconds(rest)) }
    }

    /// What a meeting's document keeps of the pause, and what that makes of the mapping from the
    /// transcript to the video: a moment before the pause is where it was, one inside it is not in the
    /// video, and one after it is earlier in the video by the time that was cut. The transcript says
    /// where the video stops and goes on.
    func checkPausedMeetingEntry(_ entry: MeetingScreenRecording, folder: MeetingFolder) {
        func text(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "none" }
        print("pauses:            \(entry.pauses.map { String(format: "%.2f-%.2f", $0.start, $0.end) }.joined(separator: ", ")), offset \(text(entry.offsetSeconds)), length \(text(entry.durationSeconds)) s")
        check("meeting.json keeps the pause", entry.pauses.count == 1 && abs((entry.pauses.first?.length ?? 0) - options.pauseFor) < 0.5)
        guard let timeline = entry.timeline, let pause = entry.pauses.first else {
            check("the document places the video on the transcript", false)
            return
        }
        let offset = timeline.offsetSeconds
        let before = timeline.videoSeconds(atMeetingTime: offset + pause.start - 0.5)
        let inside = timeline.videoSeconds(atMeetingTime: offset + pause.start + pause.length / 2)
        let after = timeline.videoSeconds(atMeetingTime: offset + pause.end + 0.5)
        print("mapping:           0.5 s before the pause -> \(text(before)), inside it -> \(text(inside)), 0.5 s after it -> \(text(after)) (the video is \(text(entry.durationSeconds)) s)")
        check("a moment before the pause is where it was", before.map { abs($0 - (pause.start - 0.5)) < 0.01 } == true)
        check("a moment inside the pause is not in the video", inside == nil)
        check("a moment after the pause is earlier in the video by the time cut out", after.map { abs($0 - (pause.start + 0.5)) < 0.01 } == true)
        let transcript = (try? String(contentsOf: folder.transcriptFile, encoding: .utf8)) ?? ""
        let lines = transcript.split(separator: "\n").filter { $0.contains("Screen recording") }
        for line in lines { print("transcript.md:     \(line)") }
        check("transcript.md says where the video begins, stops and goes on",
              lines.count == 3 && lines.first?.contains("Screen recording: recordings/") == true
              && lines.contains { $0.contains(MeetingScreenRecording.pausedNote) } && lines.contains { $0.contains(MeetingScreenRecording.resumedNote) })
    }

    /// What the result says of the pause: how many, how long, and that the file is as long as what was
    /// recorded and not as long as the wall clock.
    func checkPausedResult(_ outcome: ScreenRecordingOutcome, fileSeconds: TimeInterval?) {
        let wall = options.seconds
        print("pauses:            \(outcome.pauseCount) for \(String(format: "%.2f", outcome.pausedSeconds)) s; spans \(outcome.pauses.map { String(format: "%.2f–%.2f", $0.start, $0.end) }.joined(separator: ", ")); \(outcome.pauseSentence ?? "no sentence")")
        if options.stopsWhilePaused {
            // The file ends where the pause began, so there is no cut in it: nothing is counted or said, and
            // the document, the card and the row agree.
            check("a pause the recording was stopped in is not counted: the file has no cut there",
                  outcome.pauseCount == 0 && outcome.pauses.isEmpty && outcome.pausedSeconds == 0)
            check("so the outcome says nothing of pauses, and there is no banner", outcome.pauseSentence == nil && surprisingBanners.isEmpty)
        } else {
            check("the result counts one pause of about the time it lasted",
                  outcome.pauseCount == 1 && abs(outcome.pausedSeconds - options.pauseFor) < 0.5)
            check("the outcome says so in one plain sentence, and it is not a banner",
                  outcome.pauseSentence?.hasPrefix("Paused once") == true && surprisingBanners.isEmpty)
        }
        check("the recorded time is the wall clock without the pause",
              outcome.duration > 0.5 && outcome.duration < wall - options.pauseFor + 1.2)
        if let fileSeconds {
            check("the file is as long as what was recorded", abs(fileSeconds - outcome.duration) < 0.4)
        }
        if !options.stopsWhilePaused {
            check("the span of the pause is where it was asked for",
                  outcome.pauses.count == 1 && abs((outcome.pauses.first?.start ?? 0) - (recordedBeforePause ?? 0)) < 0.3)
        }
    }
}
