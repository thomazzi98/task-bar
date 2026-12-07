import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: pausing from the interface")
struct ScreenRecordingPauseInterfaceTests {
    private func phase(after events: [ScreenRecordingPhase.Event], from start: ScreenRecordingPhase) -> ScreenRecordingPhase {
        var phase = start
        for event in events { _ = phase.handle(event) }
        return phase
    }

    // MARK: The phase

    @Test func aPauseNeedsARecordingAndAResumeNeedsAPause() {
        var phase = ScreenRecordingPhase.recording
        #expect(phase.handle(.pauseRequested) == [.pauseRecorder])
        #expect(phase == .paused)
        #expect(phase.handle(.resumeRequested) == [.resumeRecorder])
        #expect(phase == .recording)
    }

    @Test func aPauseOrAResumeInAnyOtherPhaseChangesNothingAndAsksForNothing() {
        for other in [ScreenRecordingPhase.idle, .choosing, .countingDown, .finishing] {
            var phase = other
            #expect(phase.handle(.pauseRequested).isEmpty)
            #expect(phase.handle(.resumeRequested).isEmpty)
            #expect(phase == other)
        }
        var recording = ScreenRecordingPhase.recording
        #expect(recording.handle(.resumeRequested).isEmpty)
        var paused = ScreenRecordingPhase.paused
        #expect(paused.handle(.pauseRequested).isEmpty)
        #expect(paused == .paused)
    }

    @Test func aPauseAskedWhileTheRecorderStartsIsCarriedToItAndTheRecordingBeginsPaused() {
        var phase = ScreenRecordingPhase.starting
        #expect(phase.handle(.pauseRequested) == [.pauseRecorder], "it is not silently dropped: the recorder keeps it")
        #expect(phase == .starting, "the phase waits for the start to succeed")
        #expect(phase.handle(.startSucceededPaused).isEmpty)
        #expect(phase == .paused)
        #expect(phase.handle(.resumeRequested) == [.resumeRecorder])
        #expect(phase == .recording)
    }

    @Test func aResumeWhileTheRecorderStartsTakesAPendingPauseBackAndTheRecordingBeginsRecording() {
        var phase = ScreenRecordingPhase.starting
        _ = phase.handle(.pauseRequested)
        #expect(phase.handle(.resumeRequested) == [.resumeRecorder])
        #expect(phase == .starting)
        _ = phase.handle(.startSucceeded)
        #expect(phase == .recording)
    }

    @Test func aStartThatSucceededPausedMeansNothingOutsideAStart() {
        for other in [ScreenRecordingPhase.idle, .choosing, .countingDown, .recording, .paused, .finishing] {
            var phase = other
            #expect(phase.handle(.startSucceededPaused).isEmpty)
            #expect(phase == other)
        }
    }

    @Test func aPausedStartFailingOrBeingStoppedGoesBackToIdleLikeAnyOther() {
        var failed = ScreenRecordingPhase.starting
        _ = failed.handle(.pauseRequested)
        _ = failed.handle(.startFailed)
        #expect(failed == .idle)
        var stopped = ScreenRecordingPhase.starting
        _ = stopped.handle(.pauseRequested)
        #expect(stopped.handle(.stopRequested) == [.beginStopping])
    }

    @Test func aRecordingThatEndsByItselfStartsFinishingAtOnceWhetherItWasPausedOrNot() {
        for running in [ScreenRecordingPhase.recording, .paused] {
            var phase = running
            #expect(phase.handle(.endingByItself).isEmpty)
            #expect(phase == .finishing)
            // What the icon offered a moment ago is not offered any more, and a Resume does nothing.
            #expect(phase.handle(.resumeRequested).isEmpty)
            #expect(phase.handle(.pauseRequested).isEmpty)
            #expect(!phase.canResume && !phase.canPause)
            #expect(phase.handle(.endedByItself).isEmpty)
            #expect(phase == .idle)
        }
    }

    @Test func endingByItselfMeansNothingWhereThereIsNoRecordingToEnd() {
        for other in [ScreenRecordingPhase.idle, .choosing, .countingDown, .starting, .finishing] {
            var phase = other
            #expect(phase.handle(.endingByItself).isEmpty)
            #expect(phase == other)
        }
    }

    @Test func thePauseKeyIsHeldFromTheStartOfARecordingUntilItEndsAndNeverOtherwise() {
        let held: [ScreenRecordingPhase] = [.starting, .recording, .paused]
        let free: [ScreenRecordingPhase] = [.idle, .choosing, .countingDown, .finishing]
        for phase in held { #expect(phase.registersPauseHotKey, "\(phase)") }
        for phase in free { #expect(!phase.registersPauseHotKey, "\(phase)") }
    }

    @Test func stopWorksFromPausedWhicheverControlAsksForIt() {
        for event in [ScreenRecordingPhase.Event.toggleRequested, .stopRequested] {
            var phase = ScreenRecordingPhase.paused
            #expect(phase.handle(event) == [.beginStopping])
            #expect(phase == .finishing)
        }
    }

    @Test func aRecordingThatEndsByItselfWhilePausedIsOver() {
        #expect(phase(after: [.endedByItself], from: .paused) == .idle)
        #expect(phase(after: [.finished], from: .paused) == .idle)
    }

    @Test func aPauseThatArrivesWhileTheFileIsBeingFinishedDoesNotBringTheRecordingBack() {
        var phase = ScreenRecordingPhase.paused
        _ = phase.handle(.stopRequested)
        #expect(phase.handle(.pauseRequested).isEmpty)
        #expect(phase.handle(.resumeRequested).isEmpty)
        #expect(phase == .finishing)
    }

    @Test func aPausedRecordingGoesThroughEveryPhaseInOrder() {
        var phase = ScreenRecordingPhase.idle
        var seen = [phase]
        let events: [ScreenRecordingPhase.Event] = [
            .toggleRequested, .pickerChose, .startSucceeded, .pauseRequested, .resumeRequested, .pauseRequested, .toggleRequested, .finished
        ]
        for event in events {
            _ = phase.handle(event)
            seen.append(phase)
        }
        #expect(seen == [.idle, .choosing, .starting, .recording, .paused, .recording, .paused, .finishing, .idle])
    }

    @Test func aPausedRecordingStillHasTheStopIconAndAFileToKeep() {
        #expect(ScreenRecordingPhase.paused.showsStopControl)
        #expect(ScreenRecordingPhase.paused.stopControlIsEnabled)
        #expect(ScreenRecordingPhase.paused.holdsAFile)
        #expect(ScreenRecordingPhase.paused.isBusy)
        #expect(ScreenRecordingPhase.paused.needsMarkOnMainIcon(stopIconIsVisible: false))
        #expect(!ScreenRecordingPhase.paused.needsMarkOnMainIcon(stopIconIsVisible: true))
    }

    @Test func thePausedIconHasAShapeOfItsOwnAndNeverChangesAfterwards() {
        #expect(ScreenRecordingPhase.paused.stopSymbol == "pause.circle")
        let symbols = [ScreenRecordingPhase.recording, .paused, .finishing].map(\.stopSymbol)
        #expect(Set(symbols).count == 3)
        // Never a filled or coloured symbol: the menu bar draws a template in its own colour.
        #expect(symbols.allSatisfy { !$0.contains("fill") && !$0.contains("record") })
    }

    @Test func onlyARecordingCanBePausedAndOnlyAPausedOneResumed() {
        #expect(ScreenRecordingPhase.recording.canPause)
        #expect(!ScreenRecordingPhase.paused.canPause)
        #expect(ScreenRecordingPhase.paused.canResume)
        #expect(!ScreenRecordingPhase.recording.canResume)
        #expect(ScreenRecordingPhase.recording.isRunning && ScreenRecordingPhase.paused.isRunning)
        #expect(!ScreenRecordingPhase.finishing.isRunning)
    }

    // MARK: The words

    @Test func theMenusOfferPauseResumeAndStopWithTheRecordedTime() {
        #expect(ScreenRecordingLabels.pauseMenuItem(for: .recording) == "Pause Screen Recording")
        #expect(ScreenRecordingLabels.pauseMenuItem(for: .paused) == "Resume Screen Recording")
        for other in [ScreenRecordingPhase.idle, .choosing, .starting, .finishing] {
            #expect(ScreenRecordingLabels.pauseMenuItem(for: other) == nil)
        }
        let paused = ScreenRecordingLabels.menuItem(for: .paused, elapsed: 134)
        #expect(paused.isEnabled)
        #expect(paused.title.contains("2:14"))
        #expect(ScreenRecordingLabels.panelItem(for: .paused) == (ScreenRecordingLabels.stopPanelItem, true))
    }

    @Test func aRightClickOnTheStopIconOffersPauseOrResumeAndStopAndNothingWhileFinishing() {
        let recording = ScreenRecordingLabels.iconMenu(for: .recording, elapsed: 5)
        #expect(recording.map(\.action) == [.pauseOrResume, .stop])
        #expect(recording.first?.title == "Pause Screen Recording")
        let paused = ScreenRecordingLabels.iconMenu(for: .paused, elapsed: 75)
        #expect(paused.first?.title == "Resume Screen Recording")
        #expect(paused.last?.title.contains("1:15") == true)
        #expect(ScreenRecordingLabels.iconMenu(for: .finishing, elapsed: 0).isEmpty)
        #expect(ScreenRecordingLabels.iconMenu(for: .idle, elapsed: 0).isEmpty)
    }

    @Test func thePausedIconSaysPausedAndThatAClickStillStops() {
        let help = ScreenRecordingLabels.iconHelp(for: .paused)
        #expect(help.hasPrefix("Paused"))
        #expect(help.contains("stop"))
        #expect(ScreenRecordingLabels.iconHelp(for: .recording) == ScreenRecordingLabels.stopIconHelp)
        #expect(ScreenRecordingLabels.iconHelp(for: .finishing) == ScreenRecordingLabels.finishingIconHelp)
    }

    @Test func aRecordingThatBelongsToAMeetingSaysTheMeetingIsASeparateThing() {
        #expect(ScreenRecordingLabels.pauseButtonHelp(for: .recording, belongsToMeeting: true).contains("meeting keeps recording"))
        #expect(!ScreenRecordingLabels.pauseButtonHelp(for: .recording, belongsToMeeting: false).contains("meeting"))
        #expect(ScreenRecordingLabels.pauseButtonHelp(for: .paused, belongsToMeeting: false).hasPrefix("Resume"))
    }

    @Test func theStripSaysPausedWhilePaused() {
        #expect(ScreenRecordingLabels.stripTitle(for: .paused) == "Screen recording paused")
        #expect(ScreenRecordingLabels.stripTitle(for: .recording) == "Recording screen")
    }

    @Test func theLineUnderTheKeysCapturedOnlyWhileRecordingNamesWhoseKeysAreListed() {
        let both = ScreenRecordingLabels.onlyWhileRecordingCaption(meetings: true, screen: true)
        #expect(both.contains("meeting") && both.contains("pause key") && both.contains("screen"))
        let screenOnly = ScreenRecordingLabels.onlyWhileRecordingCaption(meetings: false, screen: true)
        #expect(screenOnly.contains("pause key") && !screenOnly.contains("meeting"))
        let meetingsOnly = ScreenRecordingLabels.onlyWhileRecordingCaption(meetings: true, screen: false)
        #expect(meetingsOnly.contains("meeting") && !meetingsOnly.contains("pause key"))
    }

    @Test func theSentenceAboutPausesNamesTheCountAndTheTimeLeftOutAndIsAbsentWithoutAny() {
        #expect(ScreenRecordingLabels.pauseSentence(count: 0, seconds: 0) == nil)
        #expect(ScreenRecordingLabels.pauseSentence(count: 2, seconds: 80) == "Paused 2 times, 1 min 20 s left out.")
        #expect(ScreenRecordingLabels.pauseSentence(count: 1, seconds: 7) == "Paused once, 7 s left out.")
        #expect(ScreenRecordingLabels.pauseSentence(count: 1, seconds: .nan) == nil)
    }

    // MARK: What the result and the document keep

    private func pauses(_ spans: [(Double, Double?)]) -> RecordingPauses {
        var pauses = RecordingPauses()
        for (start, end) in spans {
            pauses.pause(at: start)
            if let end { pauses.resume(at: end) }
        }
        return pauses
    }

    @Test func theResultsPausesBecomeSpansSinceTheFirstPicture() {
        let spans = pauses([(110, 114), (130, 135)]).recordedPauses(since: 100)
        #expect(spans == [RecordedPause(start: 10, end: 14), RecordedPause(start: 30, end: 35)])
    }

    @Test func aPauseStillGoingOnAtTheEndIsLeftOutBecauseTheFileEndsWhereItBegan() {
        let spans = pauses([(110, 114), (130, nil)]).recordedPauses(since: 100)
        #expect(spans == [RecordedPause(start: 10, end: 14)])
    }

    @Test func aPauseBeforeTheFirstPictureIsNotInTheFileAndOneThatBeganBeforeItIsCutToBeginThere() {
        let spans = pauses([(90, 95), (98, 103)]).recordedPauses(since: 100)
        #expect(spans == [RecordedPause(start: 0, end: 3)])
    }

    @Test func aResultWithNoPictureKeepsNoPauses() {
        var statistics = ScreenRecordingStatistics()
        statistics.pauses = pauses([(10, 12)])
        let result = ScreenRecordingResult(
            file: nil, duration: 0, bytes: 0, size: RecordingPixelSize(width: 2, height: 2),
            systemAudio: .notRequested, microphone: .notRequested, reason: .stoppedByPerson, statistics: statistics
        )
        #expect(result.recordedPauses.isEmpty)
    }

    private func result(pauseSpans: [(Double, Double?)], origin: Double = 100, file: URL? = URL(fileURLWithPath: "/tmp/a.mp4")) -> ScreenRecordingResult {
        var statistics = ScreenRecordingStatistics()
        statistics.originHostSeconds = origin
        statistics.pauses = pauses(pauseSpans.map { ($0.0 + origin, $0.1.map { $0 + origin }) })
        statistics.pauseCount = statistics.pauses.count
        statistics.pausedSeconds = statistics.pauses.cuts.reduce(0) { $0 + max(($1.end ?? ($1.start + 3)) - $1.start, 0) }
        return ScreenRecordingResult(
            file: file, duration: 30, bytes: 1000, size: RecordingPixelSize(width: 2, height: 2),
            systemAudio: .recorded, microphone: .recorded, reason: .stoppedByPerson, statistics: statistics
        )
    }

    @Test func theOutcomeSaysWhatWasPausedInOnePlainSentenceAndRaisesNoNotice() {
        let outcome = ScreenRecordingOutcome(result: result(pauseSpans: [(10, 14), (20, 36)]), subject: "Display", endedByItself: false)
        #expect(outcome.pauseSentence == "Paused 2 times, 20 s left out.")
        #expect(outcome.pauseCount == 2)
        #expect(outcome.notices.isEmpty)
        #expect(outcome.notification == nil)
    }

    @Test func theOutcomeAndTheDocumentCountTheSamePausesWhenTheRecordingWasStoppedWhilePaused() throws {
        let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/2026-11-28 1430 Weekly"))
        let file = folder.recordingsDirectory.appendingPathComponent("a.mp4")
        // One pause in the middle, and one still going on when it was stopped.
        let outcome = ScreenRecordingOutcome(result: result(pauseSpans: [(10, 14), (20, nil)], file: file), subject: "Display", endedByItself: false)
        #expect(outcome.pauseSentence == "Paused once, 4 s left out.")
        let entry = try #require(outcome.meetingEntry(startedAt: referenceDate, in: folder, offsetSeconds: 100))
        #expect(entry.pauses == [RecordedPause(start: 10, end: 14)])
        #expect(outcome.pauseCount == entry.pauses.count)
        #expect(outcome.pausedSeconds == entry.pauses.reduce(0) { $0 + $1.length })
        let row = ScreenRecordingItem(file: file, name: "a", startedAt: referenceDate, bytes: 1, offsetSeconds: 100, pauses: entry.pauses)
        #expect(row.pauseSentence == outcome.pauseSentence, "the card and the row, later, say the same")
        // The transcript never says "resumed" for a pause that ended the recording.
        #expect(entry.transcriptMarkers.map(\.at) == [100, 110, 114])
    }

    @Test func aRecordingStoppedWhilePausedAsItBeganHasNoPausesToSay() {
        let outcome = ScreenRecordingOutcome(result: result(pauseSpans: [(0, nil)]), subject: "Display", endedByItself: false)
        #expect(outcome.pauseSentence == nil)
        #expect(outcome.pauses.isEmpty)
    }

    @Test func theOutcomeSaysNothingOfPausesForARecordingThatWasNeverPausedOrHasNoFile() {
        #expect(ScreenRecordingOutcome(result: result(pauseSpans: []), subject: "Display", endedByItself: false).pauseSentence == nil)
        let none = ScreenRecordingOutcome(result: result(pauseSpans: [(10, 14)], file: nil), subject: "Display", endedByItself: false)
        #expect(none.pauseSentence == nil)
    }

    @Test func aMeetingsEntryCarriesThePausesOfTheRecordingAndASavedAndLoadedOneKeepsThem() throws {
        let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/2026-11-28 1430 Weekly"))
        let file = folder.recordingsDirectory.appendingPathComponent("a.mp4")
        let outcome = ScreenRecordingOutcome(result: result(pauseSpans: [(10, 14)], file: file), subject: "Display", endedByItself: false)
        let entry = try #require(outcome.meetingEntry(startedAt: referenceDate, in: folder, offsetSeconds: 312))
        #expect(entry.pauses == [RecordedPause(start: 10, end: 14)])

        let data = try JSONFileStore<Meeting>.makeEncoder().encode(Meeting(screenRecordings: [entry]))
        let loaded = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: data)
        #expect(loaded.screenRecordings == [entry])
    }

    @Test func anEntryFromBeforePausesWereKeptLoadsWithNoneAndAnUnreadableOneLoadsWithNone() throws {
        let json = """
        {"id":"11111111-2222-3333-4444-555555555555","screenRecordings":[
          {"file":"recordings/a.mp4","durationSeconds":60,"offsetSeconds":5},
          {"file":"recordings/b.mp4","pauses":"often"},
          {"file":"recordings/c.mp4","pauses":[{"start":"soon","end":3},{"start":4,"end":9}]}
        ]}
        """
        let meeting = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: Data(json.utf8))
        #expect(meeting.screenRecordings[0].pauses.isEmpty)
        #expect(meeting.screenRecordings[1].pauses.isEmpty)
        #expect(meeting.screenRecordings[2].pauses.contains(RecordedPause(start: 4, end: 9)))
    }

    @Test func aRowSaysWhatWasPausedOnlyWhenSomethingWas() {
        var item = ScreenRecordingItem(file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: referenceDate, bytes: 1)
        #expect(item.pauseSentence == nil)
        item.pauses = [RecordedPause(start: 5, end: 25), RecordedPause(start: 40, end: 100)]
        #expect(item.pauseSentence == "Paused 2 times, 1 min 20 s left out.")
    }

    // MARK: The transcript

    private func entry(offset: Double?, duration: Double = 60, pauses: [RecordedPause] = []) -> MeetingScreenRecording {
        MeetingScreenRecording(
            file: "recordings/a.mp4", subject: "Display", startedAt: referenceDate, durationSeconds: duration, bytes: 1,
            offsetSeconds: offset, pauses: pauses
        )
    }

    @Test func theTranscriptSaysWhereTheVideoBeginsAndWhereItStopsAndGoesOn() {
        let markers = entry(offset: 100, pauses: [RecordedPause(start: 10, end: 14), RecordedPause(start: 30, end: 35)]).transcriptMarkers
        #expect(markers.map(\.at) == [100, 110, 114, 130, 135])
        #expect(markers.first?.text?.hasPrefix("Screen recording: recordings/a.mp4") == true)
        #expect(markers[1].text == MeetingScreenRecording.pausedNote)
        #expect(markers[2].text == MeetingScreenRecording.resumedNote)
    }

    @Test func aRecordingNeverPausedHasTheOneLineItAlwaysHadAndOneWithoutAPlaceHasNone() {
        let plain = entry(offset: 312)
        #expect(plain.transcriptMarkers == [plain.transcriptMarker].compactMap { $0 })
        #expect(entry(offset: nil, pauses: [RecordedPause(start: 1, end: 2)]).transcriptMarkers.isEmpty)
    }

    @Test func theTranscriptLinesOfPausesSortBetweenTheTurnsTheyFallBetween() {
        let markers = entry(offset: 100, pauses: [RecordedPause(start: 10, end: 14)]).transcriptMarkers
        let turns = [
            SpeakerTurn(speaker: .me, start: 105, end: 108, text: "before", segmentIDs: ["a"], isPending: false, id: "a"),
            SpeakerTurn(speaker: .them, start: 120, end: 124, text: "after", segmentIDs: ["b"], isPending: false, id: "b")
        ]
        let document = TranscriptMarkdown.document(
            title: "T", startedAt: referenceDate, timeZone: TimeZone(identifier: "UTC") ?? .current,
            turns: turns, markers: markers, names: SpeakerNames()
        )
        let lines = document.split(separator: "\n").map(String.init)
        let body = lines.filter { $0.contains("Screen recording") || $0.contains("before") || $0.contains("after") }
        #expect(body.count == 5)
        #expect(body[0].contains("Screen recording: recordings/a.mp4"))
        #expect(body[1].contains("before"))
        #expect(body[2].contains("paused"))
        #expect(body[3].contains("resumed"))
        #expect(body[4].contains("after"))
    }
}
