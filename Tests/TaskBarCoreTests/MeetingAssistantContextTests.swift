import Foundation
import Testing
@testable import TaskBarCore

@Suite("The time of the request")
struct TranscriptUpdateTimeTests {
    private let names = SpeakerNames()

    private func kept(_ segment: TranscriptSegment) -> FilteredSegment {
        FilteredSegment(segment: segment, disposition: .kept)
    }

    @Test func theBlockSaysWhenTheRequestWasMadeSoTheLastMinutesCountBackFromIt() {
        let segments = [kept(MeetingFixture.them(0, 700, 704, "Can we move the launch?", timed: false))]
        let update = MeetingTranscriptFormatter.update(
            segments: segments, cursor: TranscriptCursor(), partials: [:], names: names, now: 754
        )
        #expect(update.text == """
        <transcript_update from="11:40" to="11:44" now="12:34">
        [11:40] Them: Can we move the launch?
        </transcript_update>
        """)
    }

    @Test func aRequestAfterASilenceStillCarriesTheTimeItWasMadeAt() {
        let update = MeetingTranscriptFormatter.update(
            segments: [], cursor: TranscriptCursor(), partials: [:], names: names, now: 754
        )
        #expect(update.text == "<transcript_update now=\"12:34\">\n</transcript_update>")
        #expect(update.cursor == TranscriptCursor())
    }

    @Test func withoutATimeNothingNewStillMeansNoBlock() {
        let update = MeetingTranscriptFormatter.update(segments: [], cursor: TranscriptCursor(), partials: [:], names: names)
        #expect(update.text == nil)
    }

    @Test func wordsStillBeingSpokenAreAfterTheTimeAttributeToo() {
        let update = MeetingTranscriptFormatter.update(
            segments: [], cursor: TranscriptCursor(), partials: [.them: "and what about"], names: names, now: 65
        )
        #expect(update.text?.hasPrefix("<transcript_update now=\"1:05\">") == true)
        #expect(update.text?.contains("<partial speaker=\"Them\">and what about</partial>") == true)
    }

    @Test func theFullTranscriptForANewSessionHasNoTimeOfRequest() {
        let segments = [kept(MeetingFixture.me(0, 10, 12, "Hello", timed: false))]
        #expect(!MeetingTranscriptFormatter.full(segments: segments, names: names).contains("now="))
    }
}

@Suite("Telling the assistant about gaps in the recording")
struct RecordingGapNoteTests {
    @Test func nothingChangedMeansNoNote() {
        #expect(MeetingPrompt.recordingGapNote([]) == nil)
    }

    @Test func aMicrophoneThatStoppedIsSaidNotToMeanTheUserWasSilent() {
        let note = MeetingPrompt.recordingGapNote([.microphoneStopped(at: 754)])
        #expect(note?.contains("From 12:34 the user's microphone is no longer transcribed") == true)
        #expect(note?.contains("does not mean the user said nothing") == true)
        #expect(note?.hasPrefix("<recording_gaps>\n") == true)
        #expect(note?.hasSuffix("\n</recording_gaps>") == true)
    }

    @Test func eachChangeIsOneLineInTheOrderItHappened() throws {
        let note = try #require(MeetingPrompt.recordingGapNote([
            .paused(at: 60), .resumed(at: 125), .microphoneStopped(at: 130), .microphoneResumed(at: 190)
        ]))
        let lines = Array(note.split(separator: "\n").dropFirst().dropLast())
        #expect(lines.count == 4)
        #expect(lines.map { $0.prefix(10) } == ["From 1:00 ", "From 2:05 ", "From 2:10 ", "From 3:10 "])
        #expect(lines[0].contains("paused"))
        #expect(lines[1].contains("transcribed again"))
        #expect(lines[3].contains("transcribed again"))
    }

    @Test func onlyTheLatestFewAreSent() throws {
        let gaps = (0..<20).map { RecordingGap.paused(at: Double($0) * 10) }
        let note = try #require(MeetingPrompt.recordingGapNote(gaps))
        let lines = Array(note.split(separator: "\n").dropFirst().dropLast())
        #expect(lines.count == RecordingGap.noteLimit)
        #expect(lines.last?.hasPrefix("From 3:10") == true)
    }

    @Test func theNoteComesAfterTheOtherNotesAndBeforeTheTranscript() {
        let blocks = MeetingPrompt.blocks(
            for: MeetingAgentRequest(
                action: .whatToSayNow, transcriptUpdate: "<transcript_update/>",
                languageNote: "LANGUAGE", renameNote: "RENAME", gapNote: "GAPS"
            ),
            spokenLanguage: "Portuguese", answerLanguage: "English"
        )
        guard blocks.count == 5,
              case .text(let first) = blocks[0], case .text(let second) = blocks[1], case .text(let third) = blocks[2],
              case .text(let fourth) = blocks[3]
        else {
            Issue.record("expected five text blocks, got \(blocks.count)")
            return
        }
        #expect([first, second, third, fourth] == ["LANGUAGE", "RENAME", "GAPS", "<transcript_update/>"])
    }

    @Test func aRequestWithNoGapAddsNoBlock() {
        let blocks = MeetingPrompt.blocks(
            for: MeetingAgentRequest(action: .whatToSayNow, transcriptUpdate: "<transcript_update/>"),
            spokenLanguage: "Portuguese", answerLanguage: "English"
        )
        #expect(blocks.count == 2)
    }

    @Test func theSystemPromptSaysWhatTheNoteIs() {
        let prompt = MeetingPrompt.systemPrompt(spokenLanguage: "English", answerLanguage: "English")
        #expect(prompt.contains("<recording_gaps>"))
    }
}

@Suite("A screen recording on the meeting's transcript")
struct ScreenRecordingOnTheTranscriptTests {
    private func entry(offset: TimeInterval?, duration: TimeInterval = 808) -> MeetingScreenRecording {
        MeetingScreenRecording(
            file: "recordings/2026-11-28 1430 Safari.mp4", subject: "Safari", startedAt: referenceDate,
            durationSeconds: duration, bytes: 1, offsetSeconds: offset
        )
    }

    @Test func theOffsetIsTheMeetingsClockWhenItWasAskedForPlusWhatTheStartTook() {
        let requested = referenceDate
        let offset = ScreenRecordingOffset.seconds(
            meetingTimeAtRequest: 300, requestedAt: requested, firstFrameAt: requested.addingTimeInterval(0.8)
        )
        #expect(abs(offset - 300.8) < 0.0001)
    }

    @Test func aStartThatReportsAnEarlierTimeNeverMovesTheOffsetBack() {
        let offset = ScreenRecordingOffset.seconds(
            meetingTimeAtRequest: 300, requestedAt: referenceDate, firstFrameAt: referenceDate.addingTimeInterval(-2)
        )
        #expect(offset == 300)
        #expect(ScreenRecordingOffset.seconds(meetingTimeAtRequest: -1, requestedAt: referenceDate, firstFrameAt: referenceDate) == 0)
    }

    @Test func theOffsetIsKeptInTheDocumentAndReadBack() throws {
        let original = entry(offset: 312.4)
        let data = try JSONFileStore<Meeting>.makeEncoder().encode(Meeting(screenRecordings: [original]))
        let loaded = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: data)
        #expect(loaded.screenRecordings == [original])
        #expect(loaded.screenRecordings.first?.offsetSeconds == 312.4)
    }

    @Test func anEntryFromBeforeTheOffsetWasKeptHasNone() throws {
        let json = #"{"id":"11111111-2222-3333-4444-555555555555","screenRecordings":[{"file":"recordings/a.mp4"}]}"#
        let meeting = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: Data(json.utf8))
        #expect(meeting.screenRecordings.first?.offsetSeconds == nil)
    }

    @Test func anOffsetThatCannotBeRightIsReadAsNone() throws {
        let json = """
        {"id":"11111111-2222-3333-4444-555555555555","screenRecordings":[
          {"file":"recordings/a.mp4","offsetSeconds":"soon"},
          {"file":"recordings/b.mp4","offsetSeconds":-4}
        ]}
        """
        let meeting = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: Data(json.utf8))
        #expect(meeting.screenRecordings.map(\.offsetSeconds) == [nil, nil])
        #expect(meeting.screenRecordings[0].file == "recordings/a.mp4")
    }

    @Test func theTranscriptNoteNamesTheFileAndHowLongItRuns() {
        #expect(entry(offset: 312).transcriptNote == "Screen recording: recordings/2026-11-28 1430 Safari.mp4, 13:28")
        #expect(entry(offset: 312, duration: 0).transcriptNote == "Screen recording: recordings/2026-11-28 1430 Safari.mp4")
    }

    @Test func aRecordingWithNoKnownPlaceLeavesNoMarker() {
        #expect(entry(offset: nil).transcriptMarker == nil)
        let marker = entry(offset: 312).transcriptMarker
        #expect(marker?.at == 312)
        #expect(marker?.kind == .note)
    }

    @Test func transcriptMdShowsTheRecordingWhereItsVideoBegins() throws {
        let marker = try #require(entry(offset: 312).transcriptMarker)
        let turns = [
            SpeakerTurn(speaker: .them, start: 300, end: 304, text: "Before it", segmentIDs: ["a"], isPending: false, id: "a"),
            SpeakerTurn(speaker: .me, start: 330, end: 334, text: "After it", segmentIDs: ["b"], isPending: false, id: "b")
        ]
        let text = TranscriptMarkdown.document(
            title: "Review", startedAt: referenceDate, timeZone: .gmt, turns: turns, markers: [marker], names: SpeakerNames()
        )
        let lines = text.split(separator: "\n").map(String.init)
        let before = try #require(lines.firstIndex { $0.hasPrefix("[5:00]") })
        let note = try #require(lines.firstIndex { $0.hasPrefix("_[5:12] Screen recording: recordings/") })
        let after = try #require(lines.firstIndex { $0.hasPrefix("[5:30]") })
        #expect(before < note && note < after)
        #expect(lines[note].hasSuffix(", 13:28_"))
    }

    @Test func theEntryTheOutcomeMakesCarriesTheOffset() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let folder = try MeetingStore(root: temp.url).createMeeting(Meeting(title: "Review"))
        let file = folder.recordingsDirectory.appendingPathComponent("2026-11-28 1430 Safari.mp4")
        let result = ScreenRecordingResult(
            file: file, duration: 134, bytes: 9_000_000, size: RecordingPixelSize(width: 1920, height: 1080),
            systemAudio: .recorded, microphone: .recorded, reason: .stoppedByPerson
        )
        let outcome = ScreenRecordingOutcome(result: result, subject: "Safari", endedByItself: false)
        let made = outcome.meetingEntry(startedAt: referenceDate, in: folder, offsetSeconds: 312)
        #expect(made?.offsetSeconds == 312)
        #expect(outcome.meetingEntry(startedAt: referenceDate, in: folder)?.offsetSeconds == nil)
    }

    @Test func theMeetingRowSaysWhereItBeginsOnlyWhenAskedAndOnlyWhenItKnows() {
        var item = ScreenRecordingItem(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: Date(timeIntervalSince1970: 1_795_000_000),
            bytes: 143 * 1_048_576, offsetSeconds: 312
        )
        #expect(item.detailLine(duration: 754, showsOffset: true).hasPrefix("from 5:12 · 13 min · "))
        #expect(!item.detailLine(duration: 754).contains("from"))
        item.offsetSeconds = nil
        #expect(!item.detailLine(duration: 754, showsOffset: true).contains("from"))
    }
}

@Suite("What the panel says about the screen recording")
struct ScreenRecordingWithTheMeetingWordsTests {
    @Test func notTranscribingTheMicrophoneIsNotTakenForTheVoiceMissingFromTheVideo() {
        let plain = MeetingLabels.microphoneOffHelp(screenRecordingRuns: false)
        let running = MeetingLabels.microphoneOffHelp(screenRecordingRuns: true)
        #expect(!plain.contains("screen recording"))
        #expect(running.hasPrefix(plain))
        #expect(running.contains("A screen recording that is running still records it if its microphone is on."))
    }

    @Test func theMetersTooltipSaysTheSameOnlyWhileTheMicrophoneIsOffAndTheScreenIsRecorded() {
        #expect(MeetingLabels.microphoneMeterHelp(isOff: false, screenRecordingRuns: true) == "Your microphone")
        #expect(!MeetingLabels.microphoneMeterHelp(isOff: true, screenRecordingRuns: false).contains("screen recording"))
        #expect(MeetingLabels.microphoneMeterHelp(isOff: true, screenRecordingRuns: true).contains("still records it"))
    }

    @Test func pausingTheMeetingIsSaidNotToPauseTheScreenRecording() {
        #expect(ScreenRecordingLabels.stripMarkHelp(meetingIsPaused: false) == ScreenRecordingLabels.meetingStripMarkHelp)
        #expect(ScreenRecordingLabels.stripMarkHelp(meetingIsPaused: true).contains("pausing the meeting does not pause it"))
        #expect(MeetingLabels.pausedWhileRecordingTheScreen.contains("screen recording is still running"))
    }

    @Test func theSleepNoticeSaysTheRecordingStopped() {
        #expect(MeetingLabels.screenRecordingStoppedForSleep == "The screen recording stopped when the Mac slept.")
    }

    @Test func theCallAppsMuteIsSaidToBeOutOfSight() {
        #expect(MeetingLabels.microphoneRowHelp.contains("even when the call app has you muted"))
        #expect(MeetingLabels.microphoneRowHelp.contains(MeetingLabels.microphoneTranscription(isOff: false)))
        #expect(MeetingLabels.microphoneRowHelp.contains("a screen recording has its own microphone switch"))
    }
}
