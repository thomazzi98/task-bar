import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: from a line of the transcript to a moment of the video")
struct RecordingVideoTimelineTests {
    private func make(offset: Double? = 100, duration: Double = 60, pauses: [RecordedPause] = []) -> RecordingVideoTimeline? {
        RecordingVideoTimeline(offsetSeconds: offset, duration: duration, pauses: pauses)
    }

    @Test func withoutPausesTheVideoIsTheTranscriptMinusTheOffset() throws {
        let timeline = try #require(make())
        #expect(timeline.videoSeconds(atMeetingTime: 100) == 0)
        #expect(timeline.videoSeconds(atMeetingTime: 112.5) == 12.5)
        #expect(abs((timeline.videoSeconds(atMeetingTime: 159.9) ?? 0) - 59.9) < 1e-9)
    }

    @Test func aLineBeforeTheVideoBeganHasNoMoment() throws {
        let timeline = try #require(make())
        #expect(timeline.videoSeconds(atMeetingTime: 99.9) == nil)
        #expect(timeline.videoSeconds(atMeetingTime: 0) == nil)
    }

    @Test func aLineAfterTheVideoEndedHasNoMoment() throws {
        let timeline = try #require(make())
        #expect(timeline.videoSeconds(atMeetingTime: 160) == nil)
        #expect(timeline.videoSeconds(atMeetingTime: 5000) == nil)
    }

    @Test func aPauseMovesEverythingAfterItBackByItsLength() throws {
        let timeline = try #require(make(pauses: [RecordedPause(start: 10, end: 14)]))
        #expect(timeline.videoSeconds(atMeetingTime: 109) == 9)
        #expect(timeline.videoSeconds(atMeetingTime: 114) == 10)
        #expect(timeline.videoSeconds(atMeetingTime: 120) == 16)
    }

    @Test func aLineInsideAPauseIsNotInTheVideo() throws {
        let timeline = try #require(make(pauses: [RecordedPause(start: 10, end: 14)]))
        #expect(timeline.videoSeconds(atMeetingTime: 110) == nil)
        #expect(timeline.videoSeconds(atMeetingTime: 113.99) == nil)
    }

    @Test func severalPausesAddUp() throws {
        let timeline = try #require(make(pauses: [RecordedPause(start: 10, end: 14), RecordedPause(start: 30, end: 35)]))
        #expect(timeline.videoSeconds(atMeetingTime: 140) == 31.0)
        #expect(timeline.videoSeconds(atMeetingTime: 150) == 41.0)
        #expect(timeline.pausedSeconds == 9)
        #expect(timeline.endMeetingSeconds == 100 + 60 + 9)
    }

    @Test func theVideoEndsWhenItsLengthIsUsedUpNotWhenTheClockSaysSo() throws {
        let timeline = try #require(make(duration: 20, pauses: [RecordedPause(start: 10, end: 14)]))
        // 20 s of video, 4 s of pause: the transcript's 24 s are over at 124.
        #expect(timeline.videoSeconds(atMeetingTime: 123.9) != nil)
        #expect(timeline.videoSeconds(atMeetingTime: 124) == nil)
    }

    @Test func aVideoWhoseOffsetIsUnknownCannotBePlaced() {
        #expect(make(offset: nil) == nil)
        #expect(make(offset: .nan) == nil)
        #expect(make(offset: -3) == nil)
    }

    @Test func aVideoWithNoKnownLengthCannotBePlaced() {
        #expect(make(duration: 0) == nil)
        #expect(RecordingVideoTimeline(offsetSeconds: 5, duration: nil) == nil)
        #expect(make(duration: .infinity) == nil)
    }

    @Test func pausesInAnyOrderOrOverlappingOrDamagedNeverCountASecondTwice() throws {
        let timeline = try #require(make(pauses: [
            RecordedPause(start: 30, end: 35),
            RecordedPause(start: 10, end: 14),
            RecordedPause(start: 12, end: 16),
            RecordedPause(start: .nan, end: 3),
            RecordedPause(start: 40, end: 40)
        ]))
        #expect(timeline.pauses == [RecordedPause(start: 10, end: 14), RecordedPause(start: 14, end: 16), RecordedPause(start: 30, end: 35)])
        #expect(timeline.pausedSeconds == 11)
    }

    @Test func aNonFiniteTimeHasNoMoment() throws {
        let timeline = try #require(make())
        #expect(timeline.videoSeconds(atMeetingTime: .nan) == nil)
        #expect(timeline.videoSeconds(atMeetingTime: .infinity) == nil)
    }

    // MARK: Two recordings in one meeting

    @Test func theRecordingThatHoldsTheMomentIsTheOneThatOpens() throws {
        let first = try #require(make(offset: 10, duration: 50))
        let second = try #require(make(offset: 200, duration: 30, pauses: [RecordedPause(start: 5, end: 9)]))
        let recordings = [(id: "first", timeline: first), (id: "second", timeline: second)]
        #expect(TranscriptVideo.moment(atMeetingTime: 30, in: recordings) == TranscriptVideoMoment(recordingID: "first", seconds: 20))
        #expect(TranscriptVideo.moment(atMeetingTime: 215, in: recordings) == TranscriptVideoMoment(recordingID: "second", seconds: 11))
        // Between them, before both, inside the second one's pause and after both: no control.
        #expect(TranscriptVideo.moment(atMeetingTime: 100, in: recordings) == nil)
        #expect(TranscriptVideo.moment(atMeetingTime: 5, in: recordings) == nil)
        #expect(TranscriptVideo.moment(atMeetingTime: 206, in: recordings) == nil)
        #expect(TranscriptVideo.moment(atMeetingTime: 400, in: recordings) == nil)
    }

    @Test func whenTwoClaimTheSameMomentTheOneThatBeganFirstWins() throws {
        let early = try #require(make(offset: 10, duration: 50))
        let late = try #require(make(offset: 59.9, duration: 50))
        let moment = TranscriptVideo.moment(atMeetingTime: 59.95, in: [(id: "late", timeline: late), (id: "early", timeline: early)])
        #expect(moment?.recordingID == "early")
    }

    @Test func aRecordingFinishedAfterACrashWithNoOffsetOffersNoControlAndTheOthersStillDo() throws {
        let known = try #require(make(offset: 0, duration: 100))
        let recovered = make(offset: nil, duration: 100)
        #expect(recovered == nil)
        let all = [(id: "known", timeline: known)] + (recovered.map { [(id: "recovered", timeline: $0)] } ?? [])
        #expect(TranscriptVideo.moment(atMeetingTime: 50, in: all)?.recordingID == "known")
    }

    @Test func nothingToPlayMeansNoMoment() {
        #expect(TranscriptVideo.moment(atMeetingTime: 5, in: []) == nil)
    }

    // MARK: From the meeting's document and the library

    @Test func anEntryAndAnItemBuildTheSameTimeline() throws {
        let pauses = [RecordedPause(start: 10, end: 14)]
        let entry = MeetingScreenRecording(
            file: "recordings/a.mp4", subject: "x", startedAt: referenceDate, durationSeconds: 60, bytes: 1,
            offsetSeconds: 100, pauses: pauses
        )
        let item = ScreenRecordingItem(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: referenceDate, bytes: 1, duration: 60,
            offsetSeconds: 100, pauses: pauses
        )
        #expect(entry.timeline == item.timeline)
        #expect(entry.timeline != nil)
    }

    @Test func anItemWithoutADurationOrAnOffsetHasNoTimeline() {
        let noDuration = ScreenRecordingItem(file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: referenceDate, bytes: 1, offsetSeconds: 5)
        let noOffset = ScreenRecordingItem(file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: referenceDate, bytes: 1, duration: 9)
        #expect(noDuration.timeline == nil)
        #expect(noOffset.timeline == nil)
    }
}
