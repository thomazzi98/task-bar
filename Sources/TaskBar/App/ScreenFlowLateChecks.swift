import Foundation
import TaskBarCore

/// A real screen recorder that reports its result `extra` after its file is final, which is what a long
/// recording does when making the file takes longer than the meeting is willing to wait. The file it
/// writes is a real one, with its real pauses, so what the meeting learns of it is what it would learn
/// of a long recording. A developer command's stand-in; the recorder inside does everything else.
@available(macOS 15.0, *)
final class SlowFinishingRecorder: ScreenRecording, @unchecked Sendable {
    private let recorder: ScreenRecorder
    private let extra: Duration

    init(_ recorder: ScreenRecorder, extra: Duration) {
        self.recorder = recorder
        self.extra = extra
    }

    var onEnded: (@MainActor @Sendable (ScreenRecordingResult) -> Void)? {
        get { recorder.onEnded }
        set { recorder.onEnded = newValue }
    }
    var onEnding: (@MainActor @Sendable () -> Void)? {
        get { recorder.onEnding }
        set { recorder.onEnding = newValue }
    }
    var startedAt: Date? { recorder.startedAt }
    var finishingProgress: Double? { recorder.finishingProgress }
    var isPaused: Bool { recorder.isPaused }
    var recordedSeconds: TimeInterval { recorder.recordedSeconds }

    func start() async throws(ScreenRecordingFailure) { try await recorder.start() }
    func pause() async { await recorder.pause() }
    func resume() async { await recorder.resume() }

    func stop() async -> ScreenRecordingResult {
        let result = await recorder.stop()
        try? await Task.sleep(for: extra)
        return result
    }
}

/// What `--screen-flow --meeting <audio-file> --slow-finish <s>` checks: that a recording whose result
/// arrives after its meeting was saved is not left out of the meeting. Its entry, its pauses, the
/// transcript's lines about it and its play controls are in the saved meeting once it concludes, as they
/// would have been had it finished in time.
extension ScreenFlowRun {
    func slowFinishFlow(
        meetings: MeetingsViewModel, screen: ScreenRecordingViewModel, folder: MeetingFolder, paths: AppPaths
    ) async throws {
        print("\n== The meeting is saved before the screen recording is finished ==")
        let extra = options.slowFinish ?? 0
        note("stopping the meeting only; the recording reports \(String(format: "%.1f", extra)) s after its file is final, the meeting waits \(ScreenRecordingLimits.meetingStopWait)")
        func since(_ instant: ContinuousClock.Instant) -> Double {
            let elapsed = ContinuousClock.now - instant
            return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        }
        let stoppedAt = ContinuousClock.now
        meetings.stopRecording()
        try await wait("the meeting to be saved", timeout: .seconds(90), until: { meetings.phase == .done && !meetings.isFinalizing })
        let savedAfter = since(stoppedAt)
        let stillFinishing = screen.phase == .finishing
        print("stop to saved:     \(String(format: "%.2f", savedAfter)) s; the screen recording is \(stillFinishing ? "still being finished" : "already over")")
        check("the meeting did not wait for the recording: it was saved after the bound, not after the recording",
              savedAfter < 5 + extra - 0.5 || extra <= 0.5)

        // What the saved document says while the recording is still being finished: nothing of it.
        let store = MeetingStore(root: paths.meetingsDirectory)
        let beforeEntries = store.load(folder)?.screenRecordings.count ?? -1
        print("meeting.json:      \(beforeEntries) screen recording(s) when the meeting was saved")

        try await wait("the screen recording to conclude", timeout: .seconds(90), until: { screen.phase == .idle })
        let concludedAfter = since(stoppedAt)
        print("                   the recording concluded \(String(format: "%.2f", concludedAfter)) s after Stop, \(String(format: "%+.2f", concludedAfter - savedAfter)) s from the meeting being saved")
        note(beforeEntries >= 1
            ? "its entry was in the meeting when it was saved: it concluded in time, or while the meeting was being saved"
            : "it concluded after the meeting was saved: its entry was added to the saved meeting")

        guard let meeting = store.load(folder) else { throw ScreenFlowError("the meeting could not be read back") }
        print("meeting.json:      \(meeting.screenRecordings.count) screen recording(s) now, state \(meeting.state.rawValue)")
        check("meeting.json records the recording once it has concluded", meeting.screenRecordings.count == 1)
        guard let entry = meeting.screenRecordings.first else { return }
        print("entry:             \(entry.file), \(entry.subject), \(String(format: "%.2f", entry.durationSeconds)) s, \(entry.bytes) bytes, microphone \(entry.microphone.rawValue), Mac audio \(entry.systemAudio.rawValue), offset \(entry.offsetSeconds.map { String(format: "%.2f", $0) } ?? "none"), \(entry.pauses.count) pause(s)")
        check("the entry says where the video begins and how long it is, so it can be opened from a line", entry.timeline != nil)
        check("the video begins within a few seconds of the meeting's start", entry.offsetSeconds.map { $0 < 15 } == true)
        let url = folder.resolve(relativePath: entry.file)
        check("the file is where the entry says, final, and nothing partial is left",
              FileManager.default.fileExists(atPath: url.path) && !hasLeftovers(in: folder.recordingsDirectory))

        if options.pausesAt != nil {
            checkPausedMeetingEntry(entry, folder: folder)
        } else {
            let transcript = (try? String(contentsOf: folder.transcriptFile, encoding: .utf8)) ?? ""
            let lines = transcript.split(separator: "\n").filter { $0.contains("Screen recording") }
            for line in lines { print("transcript.md:     \(line)") }
            check("transcript.md says where the video begins", lines.count == 1 && lines.first?.contains("Screen recording: recordings/") == true)
        }
        let journal = try? MeetingJournalReader.read(at: folder.journalFile)
        let noted = journal?.markers.filter { $0.kind == .note && ($0.text ?? "").contains("Screen recording") }.count ?? 0
        print("journal:           \(noted) screen recording marker(s), ended \(journal?.end.map { "at \(Int($0.at)) s" } ?? "never")")
        check("the journal, which is the record, has the lines too", noted == entry.transcriptMarkers.count)

        let detail = MeetingDetail.load(folder: folder, meeting: meeting)
        check("the meeting's screen lists the recording with a place on the transcript, which is what puts a play control on its lines",
              detail.screenRecordings.count == 1 && detail.screenRecordings.first?.timeline == entry.timeline && entry.timeline != nil)
        if let timeline = entry.timeline {
            let moment = TranscriptVideo.moment(atMeetingTime: timeline.offsetSeconds + 0.5, in: [(id: url.path, timeline: timeline)])
            check("a moment just after the video begins maps to the video", moment?.recordingID == url.path)
        }
        check("the recording is not recorded twice if it is told again",
              ((try? MeetingLateRecording.add(entry, to: folder, in: store)) ?? .added(transcriptMarked: true)) == .alreadyThere)
        check("Finder was not asked to show it: nothing pops up over a call", revealed.isEmpty)
        try await inspect(url)
    }
}
