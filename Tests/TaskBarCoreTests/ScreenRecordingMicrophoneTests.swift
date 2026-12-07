import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: the microphone's facts and what is said about them")
struct ScreenRecordingMicrophoneTests {
    // MARK: The watch

    /// Runs `seconds` of a recording in quarter-second ticks, with a buffer every 10 ms until
    /// `stopsAt` (never, by default).
    private func run(seconds: Double, stopsAt: Double = .infinity, startsAt: Double = 0) -> MicrophoneGapWatch {
        var watch = MicrophoneGapWatch(startingAt: 1_000)
        var time = 0.0
        while time < seconds {
            time += 0.01
            if time >= startsAt, time < stopsAt { watch.microphoneArrived(at: 1_000 + time) }
            if Int((time * 100).rounded()) % 25 == 0 { watch.tick(at: 1_000 + time) }
        }
        return watch
    }

    @Test func aMicrophoneThatKeepsSendingHasNoGap() {
        #expect(run(seconds: 120).gapSeconds == 0)
    }

    @Test func aMicrophoneThatDiesPartWayIsCountedFromTheMomentItWentQuiet() {
        // It stops at 60 s of a 300 s recording.
        let watch = run(seconds: 300, stopsAt: 60)
        #expect(abs(watch.gapSeconds - 240) < 0.5, "got \(watch.gapSeconds)")
    }

    @Test func aLateBufferIsNotAGap() {
        // Nothing for 2.5 s, then it goes on: shorter than the tolerance.
        var watch = MicrophoneGapWatch(startingAt: 0)
        for second in stride(from: 0.25, through: 2.5, by: 0.25) { watch.tick(at: second) }
        watch.microphoneArrived(at: 2.6)
        for second in stride(from: 2.75, through: 10, by: 0.25) {
            watch.microphoneArrived(at: second)
            watch.tick(at: second)
        }
        #expect(watch.gapSeconds == 0)
    }

    @Test func aGapJustOverTheToleranceIsCountedWhole() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        watch.microphoneArrived(at: 1)
        watch.tick(at: 4.25)
        #expect(abs(watch.gapSeconds - 3.25) < 1e-9)
    }

    @Test func twoGapsAddUp() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        var time = 0.0
        func tickUntil(_ end: Double, delivering: Bool) {
            while time < end {
                time += 0.25
                if delivering { watch.microphoneArrived(at: time) }
                watch.tick(at: time)
            }
        }
        tickUntil(10, delivering: true)
        tickUntil(20, delivering: false)
        tickUntil(30, delivering: true)
        tickUntil(36, delivering: false)
        // 10 s and 6 s of silence, each counted from the last sound.
        #expect(abs(watch.gapSeconds - 16) < 0.6, "got \(watch.gapSeconds)")
    }

    @Test func aMicrophoneThatNeverSendsAnythingIsAGapFromTheStart() {
        let watch = run(seconds: 20, startsAt: .infinity)
        #expect(abs(watch.gapSeconds - 20) < 0.3, "got \(watch.gapSeconds)")
    }

    @Test func theClockGoingBackwardsAddsNothing() {
        var watch = MicrophoneGapWatch(startingAt: 100)
        watch.tick(at: 110)
        let counted = watch.gapSeconds
        watch.tick(at: 105)
        watch.tick(at: 90)
        #expect(watch.gapSeconds >= counted)
        #expect(watch.gapSeconds.isFinite)
    }

    // MARK: The sentence

    @Test func fewerThanFiveSecondsOfGapIsNotWorthASentence() {
        #expect(MicrophoneGapWatch.sentence(forGapSeconds: 0) == nil)
        #expect(MicrophoneGapWatch.sentence(forGapSeconds: 4.9) == nil)
        #expect(MicrophoneGapWatch.sentence(forGapSeconds: .nan) == nil)
        #expect(MicrophoneGapWatch.sentence(forGapSeconds: 5) != nil)
    }

    @Test func theSentenceSaysHowLongInTheUnitsAPersonWouldUse() throws {
        let minutes = try #require(MicrophoneGapWatch.sentence(forGapSeconds: 240))
        #expect(minutes.contains("4 minutes"))
        #expect(minutes.contains("voice is missing"))
        #expect(try #require(MicrophoneGapWatch.sentence(forGapSeconds: 62)).contains("1 minute"))
        #expect(try #require(MicrophoneGapWatch.sentence(forGapSeconds: 12)).contains("10 seconds"))
        #expect(try #require(MicrophoneGapWatch.sentence(forGapSeconds: 58)).contains("1 minute"))
    }

    // MARK: Notices

    private func result(
        microphone: RecordedAudio = .recorded, system: RecordedAudio = .recorded, gap: TimeInterval = 0,
        leveler: MicrophoneLeveler.Summary? = nil, target: CaptureTarget? = nil, systemAudioWasSilent: Bool = false
    ) -> ScreenRecordingResult {
        var statistics = ScreenRecordingStatistics()
        statistics.microphoneGapSeconds = gap
        statistics.microphoneLeveler = leveler
        if systemAudioWasSilent {
            statistics.systemAudioCounters.framesReceived = 48_000 * 6
            statistics.systemAudioPeak = 0
        }
        return ScreenRecordingResult(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), duration: 60, bytes: 1, size: RecordingPixelSize(width: 2, height: 2),
            systemAudio: system, microphone: microphone, reason: .stoppedByPerson, statistics: statistics, target: target
        )
    }

    private let veryQuiet = MicrophoneLeveler.Summary(
        speechSeconds: 20, speechLevelBeforeDecibels: -48, speechLevelAfterDecibels: -37, learnedGainDecibels: 12,
        peakAppliedGainDecibels: 12, cappedFraction: 1
    )

    @Test func aMicrophoneThatStoppedForLongEnoughIsInTheNotices() {
        let stopped = result(gap: 240)
        #expect(stopped.notices.contains { $0.contains("stopped sending sound") })
        #expect(stopped.soundNotices.count == 1)
    }

    @Test func aShortGapIsNotInTheNotices() {
        #expect(result(gap: 4).notices.isEmpty)
        #expect(result(gap: 0).notices.isEmpty)
    }

    @Test func aMicrophoneThatNeverSentAnythingIsToldOnceByItsOwnSentence() {
        let never = result(microphone: .nothingArrived, gap: 120)
        #expect(never.soundNotices == [RecordedAudio.nothingArrived.sentence(for: .microphone)].compactMap { $0 })
    }

    @Test func aMicrophoneThatWasNotAllowedHasNoGap() {
        let refused = result(microphone: .notAllowed, gap: 120)
        #expect(refused.soundNotices.count == 1)
        #expect(refused.soundNotices.first == RecordedAudio.notAllowed.sentence(for: .microphone))
    }

    @Test func aVoiceThatStayedVeryQuietIsToldToCheckTheInputVolume() {
        let quiet = result(leveler: veryQuiet)
        #expect(quiet.notices.contains { $0.contains("Input volume") })
    }

    @Test func aVoiceThatWasRaisedEnoughIsNotToldAnything() {
        let fine = MicrophoneLeveler.Summary(
            speechSeconds: 20, speechLevelBeforeDecibels: -30, speechLevelAfterDecibels: -22, learnedGainDecibels: 8,
            peakAppliedGainDecibels: 8, cappedFraction: 0
        )
        #expect(result(leveler: fine).notices.isEmpty)
    }

    @Test func nothingIsSaidAboutAVoiceWhenThereWasNoMicrophoneInTheRecording() {
        #expect(result(microphone: .notRequested, leveler: veryQuiet).notices.isEmpty)
        #expect(result(microphone: .notAllowed, leveler: veryQuiet).soundNotices.count == 1)
    }

    @Test func noLevelerAndNoSpeechSayNothing() {
        #expect(result(leveler: nil).notices.isEmpty)
        #expect(result(leveler: MicrophoneLeveler.Summary()).notices.isEmpty)
    }

    @Test func theGapIsToldBeforeTheQuietVoice() {
        let both = result(gap: 90, leveler: veryQuiet)
        #expect(both.soundNotices.count == 2)
        #expect(both.soundNotices[0].contains("stopped sending sound"))
        #expect(both.soundNotices[1].contains("Input volume"))
    }

    // MARK: A window's sound

    private let appSentence = "No sound from this app reached the recording."

    @Test func aWindowThatCarriedNoSoundIsToldAsAboutThatApp() {
        let window = result(system: .nothingArrived, target: .window(id: 5))
        #expect(window.isWindowRecording)
        #expect(window.soundNoticesWorthSaying == [appSentence])
    }

    @Test func aWindowWhoseAppPlayedNothingAndWasRecordedAsSilenceIsToldTheSame() {
        // ScreenCaptureKit sends zeros when nothing plays: the audio "arrived".
        let silent = result(system: .recorded, target: .window(id: 5), systemAudioWasSilent: true)
        #expect(silent.hasSilentSystemAudio)
        #expect(silent.soundNoticesWorthSaying == [appSentence])
    }

    @Test func aWindowThatCarriedSoundSaysNothing() {
        #expect(result(system: .recorded, target: .window(id: 5)).soundNoticesWorthSaying.isEmpty)
        var heard = ScreenRecordingStatistics()
        heard.systemAudioCounters.framesReceived = 48_000
        heard.systemAudioPeak = 0.2
        let window = ScreenRecordingResult(
            file: nil, duration: 1, bytes: 1, size: RecordingPixelSize(width: 2, height: 2), systemAudio: .recorded,
            microphone: .notRequested, reason: .stoppedByPerson, statistics: heard, target: .window(id: 5)
        )
        #expect(!window.hasSilentSystemAudio)
        #expect(window.soundNoticesWorthSaying.isEmpty)
    }

    @Test func silenceFromTheMacIsAQuietMacForADisplayAndForARegion() {
        for target in [CaptureTarget.display(id: 1), .region(displayID: 1, rect: CGRect(x: 0, y: 0, width: 10, height: 10)), nil] as [CaptureTarget?] {
            let silent = result(system: .recorded, target: target, systemAudioWasSilent: true)
            #expect(silent.hasSilentSystemAudio)
            #expect(silent.soundNoticesWorthSaying.isEmpty)
            #expect(silent.notices.isEmpty)
        }
    }

    @Test func theWindowSentenceIsNotInTheLegacyNoticesSoNothingNewAppearsUnasked() {
        let silent = result(system: .recorded, target: .window(id: 5), systemAudioWasSilent: true)
        #expect(silent.notices.isEmpty)
        #expect(silent.soundNotices.isEmpty)
    }

    @Test func aDisplayThatCarriedNoSoundIsAQuietMacAndNothingIsSaidToAPerson() {
        for target in [CaptureTarget.display(id: 1), .region(displayID: 1, rect: CGRect(x: 0, y: 0, width: 10, height: 10)), nil] as [CaptureTarget?] {
            let quietMac = result(system: .nothingArrived, target: target)
            #expect(!quietMac.isWindowRecording)
            #expect(quietMac.soundNoticesWorthSaying.isEmpty)
            #expect(quietMac.soundNotices == ["No sound from the Mac reached the recording."], "it is still listed in all")
        }
    }

    @Test func theWordingAboutTheAppIsOnlyForTheMacsSoundOfAWindow() {
        #expect(RecordedAudio.nothingArrived.sentence(for: .microphone, recording: .window(id: 5)) == RecordedAudio.nothingArrived.sentence(for: .microphone))
        #expect(RecordedAudio.recorded.sentence(for: .system, recording: .window(id: 5)) == nil)
        #expect(RecordedAudio.notAllowed.sentence(for: .system, recording: .window(id: 5)) == RecordedAudio.notAllowed.sentence(for: .system))
    }

    @Test func aMicrophoneThatGaveNothingIsStillToldForAWindowToo() {
        let window = result(microphone: .nothingArrived, system: .recorded, target: .window(id: 5))
        #expect(window.soundNoticesWorthSaying == [RecordedAudio.nothingArrived.sentence(for: .microphone)].compactMap { $0 })
    }

    @Test func theNoticesStillHaveTheRecordingsOwnFirstAndTheSoundsAfter() {
        var movie = result(system: .nothingArrived, target: .window(id: 5))
        movie.isMovieInsteadOfMP4 = true
        #expect(movie.notices.count == 2)
        #expect(movie.notices[0].contains("QuickTime"))
        #expect(movie.notices[1] == RecordedAudio.nothingArrived.sentence(for: .system))
        #expect(movie.notices == Array(movie.notices.prefix(1)) + movie.soundNotices)
        #expect(movie.soundNoticesWorthSaying == [appSentence], "the window wording is for what a person is shown")
    }

    @Test func aResultMadeWithoutATargetStillEqualsItself() {
        #expect(result() == result())
        #expect(result(target: .display(id: 1)) != result(target: .window(id: 1)))
    }

    // MARK: What the recorder reports

    @Test func theStatisticsStartEmptyAndKnowNothingOfTheMicrophone() {
        let statistics = ScreenRecordingStatistics()
        #expect(statistics.microphoneGapSeconds == 0)
        #expect(statistics.microphoneFormatChanges == 0)
        #expect(statistics.microphoneSampleRate == 0)
        #expect(statistics.microphoneLeveler == nil)
        #expect(statistics.originHostSeconds == nil)
    }
}
