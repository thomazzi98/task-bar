import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: pauses in the timeline")
struct RecordingPausesTests {
    @Test func aPauseTakesItsTimeOutOfTheRecording() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        pauses.resume(at: 14)
        #expect(pauses.recordedSeconds(at: 9, since: 0) == 9)
        #expect(pauses.recordedSeconds(at: 14, since: 0) == 10)
        #expect(pauses.recordedSeconds(at: 20, since: 0) == 16)
        #expect(pauses.removedSeconds(before: 20, since: 0) == 4)
        #expect(pauses.removedSeconds(before: 9, since: 0) == 0)
    }

    @Test func aTimeInsideAPauseIsWhereThePauseBegan() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        pauses.resume(at: 14)
        #expect(pauses.recordedSeconds(at: 12, since: 0) == 10)
        #expect(pauses.contains(12))
        #expect(pauses.contains(10), "a pause includes the moment it began")
        #expect(!pauses.contains(14), "and not the moment it ended")
        #expect(!pauses.contains(9.99))
    }

    @Test func aPauseThatIsStillGoingOnStopsTheClockAtItsStart() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        #expect(pauses.isPaused)
        #expect(pauses.pausedSince == 10)
        #expect(pauses.recordedSeconds(at: 500, since: 0) == 10)
        #expect(pauses.pausedSeconds(until: 25) == 15, "counted until the moment asked")
        #expect(pauses.contains(500))
    }

    @Test func severalPausesAddUp() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        pauses.resume(at: 12)
        pauses.pause(at: 20)
        pauses.resume(at: 25)
        pauses.pause(at: 30)
        pauses.resume(at: 31)
        #expect(pauses.count == 3)
        #expect(pauses.pausedSeconds(until: 100) == 8)
        #expect(pauses.recordedSeconds(at: 40, since: 0) == 32)
        // Between the second and third: 20 s elapsed minus the first two cuts' worth.
        #expect(pauses.recordedSeconds(at: 28, since: 0) == 28 - 2 - 5)
    }

    @Test func pausingTwiceOrResumingWhenNotPausedChangesNothing() {
        var pauses = RecordingPauses()
        let resumedNothing = pauses.resume(at: 5)
        let paused = pauses.pause(at: 10)
        let pausedAgain = pauses.pause(at: 11)
        #expect(!resumedNothing, "nothing to resume")
        #expect(paused)
        #expect(!pausedAgain, "already paused")
        #expect(pauses.count == 1)
        #expect(pauses.pausedSince == 10, "the second call did not move the start")
        let resumed = pauses.resume(at: 14)
        let resumedAgain = pauses.resume(at: 15)
        #expect(resumed)
        #expect(!resumedAgain)
        #expect(pauses.pausedSeconds(until: 100) == 4)
    }

    @Test func pausesBeforeTheFirstPictureDoNotCount() {
        var pauses = RecordingPauses()
        pauses.pause(at: 2)
        pauses.resume(at: 6)
        // The file begins at the first picture, at 8: the pause before it is not in the way.
        #expect(pauses.recordedSeconds(at: 10, since: 8) == 2)
        #expect(pauses.removedSeconds(before: 10, since: 8) == 0)
        // A pause that straddles it counts from the picture on.
        var straddling = RecordingPauses()
        straddling.pause(at: 6)
        straddling.resume(at: 10)
        #expect(straddling.removedSeconds(before: 12, since: 8) == 2)
        #expect(straddling.recordedSeconds(at: 12, since: 8) == 2)
    }

    @Test func pausesNeverOverlap() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        pauses.resume(at: 14)
        // A clock that stepped back a little still gives a pause after the last one.
        pauses.pause(at: 13)
        pauses.resume(at: 15)
        #expect(pauses.cuts.count == 2)
        #expect(pauses.cuts[1].start >= pauses.cuts[0].end ?? 0)
        #expect(pauses.pausedSeconds(until: 100) == 5)
    }

    @Test func aTimeThatIsNotANumberIsIgnored() {
        var pauses = RecordingPauses()
        let nan = pauses.pause(at: .nan)
        #expect(!nan)
        #expect(pauses.isEmpty)
        pauses.pause(at: 5)
        let infinite = pauses.resume(at: .infinity)
        #expect(!infinite)
        #expect(pauses.isPaused)
    }

    @Test func theCaptureTimeOfARecordedMomentIsTheInverse() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        pauses.resume(at: 14)
        pauses.pause(at: 20)
        pauses.resume(at: 22)
        for seconds in [0.0, 3, 9.5, 12, 15.5, 19.9] {
            let time = pauses.captureTime(ofRecorded: seconds, since: 0)
            #expect(abs(pauses.recordedSeconds(at: time, since: 0) - seconds) < 1e-9, "\(seconds)")
            #expect(!pauses.contains(time) || seconds == 10, "never inside a cut: \(seconds)")
        }
        // Right at the start of a pause is the start of it, not the end.
        #expect(pauses.captureTime(ofRecorded: 10, since: 0) == 10)
    }

    @Test func noMomentIsPastAPauseThatIsStillGoingOn() {
        var pauses = RecordingPauses()
        pauses.pause(at: 10)
        #expect(pauses.captureTime(ofRecorded: 50, since: 0) == 10)
    }

    @Test func theFileTimeIsTheOriginPlusHowFarIntoTheRecording() {
        var pauses = RecordingPauses()
        pauses.pause(at: 1_010)
        pauses.resume(at: 1_014)
        #expect(pauses.fileTime(at: 1_020, since: 1_000) == 1_016)
        #expect(pauses.fileTime(at: 1_005, since: 1_000) == 1_005)
    }
}

@Suite("Screen recording: pauses and the audio mix")
struct AudioMixerPauseTests {
    private let start = 1_000.0
    private let rate = 48_000

    private func at(_ frame: Int) -> TimeInterval { start + Double(frame) / Double(rate) }

    /// A signal in which every frame says which one it is: the value of frame `n` of the whole
    /// capture, not of the file, is `(n % 1500 + 1) / 2000`, in both channels.
    private func value(ofCapturedFrame frame: Int) -> Float { Float(frame % 1_500 + 1) / 2_000 }

    private func signal(from first: Int, frames: Int) -> [Float] {
        var samples: [Float] = []
        samples.reserveCapacity(frames * 2)
        for frame in first..<(first + frames) {
            samples.append(value(ofCapturedFrame: frame))
            samples.append(value(ofCapturedFrame: frame))
        }
        return samples
    }

    private func left(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
    }

    /// Feeds `frames` frames of the signal in buffers of `size`, one source, from `first` on.
    private func feed(_ mixer: inout AudioMixer, from first: Int, to end: Int, size: Int = 480, source: AudioMixer.Source = .system) {
        var frame = first
        while frame < end {
            let count = min(size, end - frame)
            mixer.add(signal(from: frame, frames: count), from: source, at: at(frame))
            frame += count
        }
    }

    @Test func aPauseLeavesNoGapAndNoSoundFromInsideIt() {
        var mixer = AudioMixer(startTime: start)
        feed(&mixer, from: 0, to: 12_000)
        mixer.pause(at: at(12_000))
        feed(&mixer, from: 12_000, to: 24_000)
        mixer.resume(at: at(24_000))
        feed(&mixer, from: 24_000, to: 48_000)

        let track = left(mixer.drain(upTo: at(48_000)))
        #expect(track.count == 36_000, "the paused quarter of a second is not in the track")
        for index in 0..<track.count {
            let captured = index < 12_000 ? index : index + 12_000
            #expect(track[index] == value(ofCapturedFrame: captured), "frame \(index)")
            if track[index] != value(ofCapturedFrame: captured) { break }
        }
        #expect(mixer.counters[.system]?.framesWhilePaused == 12_000)
        #expect(mixer.counters[.system]?.jumps == 0, "nothing was out of place: the cut is not a jump")
    }

    @Test func aBufferThatRunsIntoAPauseAndOneThatRunsOutOfItAreCutAtItsEdges() {
        var mixer = AudioMixer(startTime: start)
        // The pause begins and ends in the middle of a buffer.
        feed(&mixer, from: 0, to: 12_480)
        mixer.pause(at: at(12_100))
        feed(&mixer, from: 12_480, to: 24_480)
        mixer.resume(at: at(24_100))
        feed(&mixer, from: 24_480, to: 36_000)

        let track = left(mixer.drain(upTo: at(36_000)))
        #expect(track.count == 36_000 - 12_000)
        let mismatches = track.indices.filter { index in
            track[index] != value(ofCapturedFrame: index < 12_100 ? index : index + 12_000)
        }
        #expect(mismatches.isEmpty, "first mismatch at \(mismatches.first.map(String.init) ?? "none")")
    }

    @Test func aBufferThatSpansAShortPauseIsSplicedAcrossIt() {
        var mixer = AudioMixer(startTime: start)
        mixer.pause(at: at(1_000))
        mixer.resume(at: at(1_100))
        mixer.add(signal(from: 0, frames: 2_400), from: .system, at: at(0))
        let track = left(mixer.drain(upTo: at(2_400)))
        #expect(track.count == 2_300)
        let mismatches = track.indices.filter { track[$0] != value(ofCapturedFrame: $0 < 1_000 ? $0 : $0 + 100) }
        #expect(mismatches.isEmpty)
    }

    @Test func theTrackStopsAtTheCutWhileThePauseLastsHoweverFarItIsAskedToGo() {
        var mixer = AudioMixer(startTime: start)
        feed(&mixer, from: 0, to: 12_000)
        mixer.pause(at: at(12_000))
        // The recorder's clock carries on while paused, so it keeps asking for everything up to now.
        let first = mixer.drain(upTo: at(40_000))
        let again = mixer.drain(upTo: at(90_000))
        #expect(first.count / 2 == 12_000)
        #expect(again.isEmpty)
        #expect(mixer.writtenUntil == at(12_000))

        mixer.resume(at: at(90_000))
        feed(&mixer, from: 90_000, to: 98_000)
        let rest = mixer.drain(upTo: at(98_000))
        #expect(rest.count / 2 == 8_000, "the track goes on from the cut, without the time that was paused")
        #expect(left(rest) == (90_000..<98_000).map { value(ofCapturedFrame: $0) })
        #expect(mixer.duration == 20_000.0 / 48_000)
    }

    @Test func soundCapturedBeforeThePauseThatArrivesLateIsStillPlaced() {
        var mixer = AudioMixer(startTime: start)
        feed(&mixer, from: 0, to: 10_000)
        _ = mixer.drain(upTo: at(10_000))
        mixer.pause(at: at(12_000))
        // A buffer taken at 10 000..10 480 is delivered after the pause began: it is before the cut.
        mixer.add(signal(from: 10_000, frames: 2_000), from: .system, at: at(10_000))
        let late = left(mixer.drain(upTo: at(12_000)))
        #expect(late.count == 2_000)
        #expect(late == (10_000..<12_000).map { value(ofCapturedFrame: $0) })
        #expect(mixer.counters[.system]?.framesLate == 0)
    }

    @Test func soundFromAClosedPauseThatArrivesAfterTheResumeIsDroppedAndNotCountedAsLate() {
        var mixer = AudioMixer(startTime: start)
        feed(&mixer, from: 0, to: 4_800)
        mixer.pause(at: at(4_800))
        mixer.resume(at: at(9_600))
        mixer.add(signal(from: 6_000, frames: 480), from: .microphone, at: at(6_000))
        let counters = mixer.counters[.microphone]
        #expect(counters?.framesWhilePaused == 480)
        #expect(counters?.framesLate == 0)
        #expect(counters?.framesDropped == 0)
        #expect(counters?.framesPlaced == 0)
    }

    @Test func eachSourceIsCutTheSameWayAndTheyStayTogether() {
        var mixer = AudioMixer(startTime: start)
        feed(&mixer, from: 0, to: 6_000, source: .system)
        feed(&mixer, from: 0, to: 6_000, source: .microphone)
        mixer.pause(at: at(6_000))
        mixer.resume(at: at(30_000))
        feed(&mixer, from: 30_000, to: 36_000, source: .system)
        feed(&mixer, from: 30_000, to: 36_000, source: .microphone)
        let track = left(mixer.drain(upTo: at(36_000)))
        #expect(track.count == 12_000)
        // Both sources say the same thing, so the sum is twice the value, and it is the same on both
        // sides of the cut: neither source was moved against the other.
        let mismatches = track.indices.filter { index in
            let captured = index < 6_000 ? index : index + 24_000
            return abs(track[index] - AudioMixer.limit(2 * value(ofCapturedFrame: captured))) > 1e-6
        }
        #expect(mismatches.isEmpty)
    }

    @Test func drainingInStepsAcrossPausesGivesTheSameTrackAsDrainingOnce() {
        func build(into mixer: inout AudioMixer, steps: Bool) -> [Float] {
            var out: [Float] = []
            func drain(to frame: Int) {
                guard steps else { return }
                out += mixer.drain(upTo: at(frame))
            }
            feed(&mixer, from: 0, to: 7_000)
            drain(to: 5_000)
            mixer.pause(at: at(7_000))
            drain(to: 9_000)
            feed(&mixer, from: 7_000, to: 20_000)
            drain(to: 20_000)
            mixer.resume(at: at(20_000))
            feed(&mixer, from: 20_000, to: 26_000)
            drain(to: 22_000)
            mixer.pause(at: at(26_000))
            mixer.resume(at: at(30_000))
            feed(&mixer, from: 30_000, to: 36_000)
            if steps {
                drain(to: 34_000)
                out += mixer.drain(upTo: at(36_000))
            } else {
                out = mixer.drain(upTo: at(36_000))
            }
            return out
        }
        var stepped = AudioMixer(startTime: start)
        var once = AudioMixer(startTime: start)
        let a = build(into: &stepped, steps: true)
        let b = build(into: &once, steps: false)
        #expect(a.count == b.count)
        #expect(a == b)
        let expectedFrames = 19_000
        #expect(b.count / 2 == expectedFrames)
    }

    @Test func theLevelerSeesAContinuousLaneAcrossACutAndStaysDeterministic() {
        func run(steps: Bool) -> [Float] {
            var mixer = AudioMixer(startTime: start, leveler: MicrophoneLeveler())
            var out: [Float] = []
            // A quiet voice-like tone for a while, a pause, then more of it.
            func tone(_ from: Int, _ count: Int) -> [Float] {
                (0..<count).flatMap { index -> [Float] in
                    let sample = Float(sin(Double(from + index) * 0.07)) * 0.03
                    return [sample, sample]
                }
            }
            mixer.add(tone(0, 48_000), from: .microphone, at: at(0))
            if steps { out += mixer.drain(upTo: at(20_000)) }
            mixer.pause(at: at(48_000))
            if steps { out += mixer.drain(upTo: at(60_000)) }
            mixer.resume(at: at(96_000))
            mixer.add(tone(96_000, 48_000), from: .microphone, at: at(96_000))
            out += mixer.drain(upTo: at(144_000))
            return out
        }
        let stepped = run(steps: true)
        let once = run(steps: false)
        #expect(stepped.count == 96_000 * 2)
        #expect(stepped == once)
    }

    @Test func aMixerWithNoPausesBehavesAsItAlwaysDid() {
        var mixer = AudioMixer(startTime: start)
        feed(&mixer, from: 0, to: 4_800)
        #expect(mixer.pauses.isEmpty)
        #expect(mixer.drain(upTo: at(4_800)).count == 9_600)
        #expect(mixer.writtenUntil == at(4_800))
        #expect(mixer.counters[.system]?.framesWhilePaused == 0)
    }

    @Test func pausesBeforeTheTrackBeganDoNotShiftIt() {
        var before = RecordingPauses()
        before.pause(at: start - 5)
        before.resume(at: start - 3)
        var mixer = AudioMixer(startTime: start, pauses: before)
        feed(&mixer, from: 0, to: 4_800)
        let track = left(mixer.drain(upTo: at(4_800)))
        #expect(track == (0..<4_800).map { value(ofCapturedFrame: $0) })
    }
}

@Suite("Screen recording: pauses and the microphone watch")
struct MicrophoneGapWatchPauseTests {
    @Test func aPauseIsNotAGap() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        watch.microphoneArrived(at: 4)
        watch.tick(at: 4.5)
        watch.pause(at: 5)
        // An hour of nothing from the microphone while paused, however the clock carries on.
        for second in stride(from: 6.0, through: 3_600, by: 1) { watch.tick(at: second) }
        watch.resume(at: 3_605)
        watch.microphoneArrived(at: 3_605.1)
        watch.tick(at: 3_606)
        #expect(watch.gapSeconds == 0)
    }

    @Test func aMicrophoneThatCameBackDuringThePauseIsNotInAGapAfterIt() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        watch.microphoneArrived(at: 4)
        watch.pause(at: 5)
        watch.microphoneArrived(at: 30)
        watch.resume(at: 60)
        // A working microphone sends all the time, so each second of the minute after has a buffer.
        for second in stride(from: 60.0, through: 90, by: 1) {
            watch.microphoneArrived(at: second + 0.01)
            watch.tick(at: second + 0.5)
        }
        #expect(watch.gapSeconds == 0)
    }

    @Test func aMicrophoneThatDiedDuringThePauseIsAGapOnlyFromTheResume() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        watch.microphoneArrived(at: 4)
        watch.pause(at: 5)
        watch.resume(at: 60)
        watch.tick(at: 61)
        #expect(watch.gapSeconds == 0, "one second of silence is not a gap")
        watch.tick(at: 64)
        #expect(abs(watch.gapSeconds - 4) < 1e-9, "four seconds since the resume, not minutes since it was last heard")
    }

    @Test func aGapThatWasAlreadyGoingOnContinuesAfterThePauseWithoutTheTimeBetween() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        watch.tick(at: 10)
        #expect(watch.gapSeconds == 10)
        watch.pause(at: 11)
        #expect(watch.gapSeconds == 11, "counted up to the pause")
        watch.tick(at: 500)
        watch.resume(at: 600)
        watch.tick(at: 602)
        #expect(abs(watch.gapSeconds - 13) < 1e-9)
    }

    @Test func resumingWhenNotPausedChangesNothing() {
        var watch = MicrophoneGapWatch(startingAt: 0)
        watch.microphoneArrived(at: 1)
        watch.resume(at: 100)
        watch.tick(at: 5)
        #expect(watch.gapSeconds == 4, "the resume found no pause, and four seconds of silence is still a gap")
    }
}

@Suite("Screen recording: pause rules of the lifecycle")
struct PauseLifecycleTests {
    private func recording() -> (lifecycle: RecordingLifecycle, attempt: Int) {
        var lifecycle = RecordingLifecycle()
        let attempt = lifecycle.begin() ?? 0
        _ = lifecycle.startSucceeded()
        return (lifecycle, attempt)
    }

    @Test func pausingARecordingPausesItAndResumingGoesOn() {
        var (lifecycle, _) = recording()
        let paused = lifecycle.requestPause()
        #expect(paused == .pause)
        #expect(lifecycle.isPaused)
        let resumed = lifecycle.requestResume()
        #expect(resumed == .resume)
        #expect(!lifecycle.isPaused)
        #expect(lifecycle.phase == .recording, "a pause is not a phase of its own")
    }

    @Test func pausingTwiceIsTheSameAsOnce() {
        var (lifecycle, _) = recording()
        let first = lifecycle.requestPause()
        let second = lifecycle.requestPause()
        #expect(first == .pause)
        #expect(second == .unchanged)
        let resume = lifecycle.requestResume()
        let again = lifecycle.requestResume()
        #expect(resume == .resume)
        #expect(again == .unchanged)
    }

    @Test func resumingARecordingThatIsNotPausedChangesNothing() {
        var (lifecycle, _) = recording()
        let resumed = lifecycle.requestResume()
        #expect(resumed == .unchanged)
        #expect(lifecycle.phase == .recording)
    }

    @Test func aRecordingCanBePausedAndResumedAnyNumberOfTimes() {
        var (lifecycle, _) = recording()
        for _ in 0..<5 {
            let paused = lifecycle.requestPause()
            let resumed = lifecycle.requestResume()
            #expect(paused == .pause)
            #expect(resumed == .resume)
        }
    }

    @Test func aPauseDuringTheStartIsKeptAndTheRecordingBeginsPaused() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        let action = lifecycle.requestPause()
        #expect(action == .afterStart)
        #expect(lifecycle.isPausePending)
        #expect(!lifecycle.isPaused, "nothing is recording yet to be paused")
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .recording)
        #expect(lifecycle.isPaused, "it begins paused, from the first moment")
        #expect(!lifecycle.isPausePending)
    }

    @Test func pausingTwiceDuringTheStartIsStillOnePause() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        let first = lifecycle.requestPause()
        let second = lifecycle.requestPause()
        #expect(first == .afterStart)
        #expect(second == .unchanged)
    }

    @Test func aResumeDuringTheStartCancelsAPauseThatWasWaiting() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        _ = lifecycle.requestPause()
        let resumed = lifecycle.requestResume()
        #expect(resumed == .unchanged, "there was nothing recording to resume")
        #expect(!lifecycle.isPausePending)
        _ = lifecycle.startSucceeded()
        #expect(!lifecycle.isPaused)
    }

    @Test func aPauseDuringAStartThatFailsDoesNotCarryOverToTheNextTry() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        _ = lifecycle.requestPause()
        lifecycle.startDidNotSucceed()
        #expect(!lifecycle.isPausePending)
        _ = lifecycle.begin()
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .recording)
        #expect(!lifecycle.isPaused)
    }

    @Test func aPauseAfterAStopWasAskedDuringTheStartIsNotKept() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        _ = lifecycle.requestStop()
        let action = lifecycle.requestPause()
        #expect(action == .unchanged)
        #expect(!lifecycle.isPausePending)
    }

    @Test func aPauseWhileTheStartEndsInAnEndOfItsOwnIsForgotten() {
        var lifecycle = RecordingLifecycle()
        let attempt = lifecycle.begin() ?? 0
        _ = lifecycle.requestPause()
        _ = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .recordingThenEnd(.windowClosed))
        #expect(!lifecycle.isPaused, "it is over, so nothing is paused")
    }

    @Test func stoppingAPausedRecordingFinishesItLikeAnyOther() {
        var (lifecycle, _) = recording()
        _ = lifecycle.requestPause()
        let action = lifecycle.requestStop()
        #expect(action == .finishRecording)
        #expect(lifecycle.phase == .finishing)
        #expect(!lifecycle.isPaused, "it is ending, not paused")
        lifecycle.finishCompleted()
        #expect(lifecycle.phase == .finished)
    }

    @Test func aPausedRecordingThatEndsByItselfFinishesAndTheResumeFindsNothing() {
        var (lifecycle, attempt) = recording()
        _ = lifecycle.requestPause()
        let ends = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        #expect(ends)
        let resumed = lifecycle.requestResume()
        #expect(resumed == .unchanged, "the stream ended by itself: there is nothing to go on with")
        let paused = lifecycle.requestPause()
        #expect(paused == .unchanged)
        #expect(lifecycle.phase == .finishing)
    }

    @Test func pausingAnIdleFinishingOrFinishedRecorderChangesNothing() {
        var idle = RecordingLifecycle()
        let onIdle = idle.requestPause()
        #expect(onIdle == .unchanged)
        let resumeIdle = idle.requestResume()
        #expect(resumeIdle == .unchanged)
        #expect(idle.phase == .idle, "it did not start or finish anything")

        var (finishing, _) = recording()
        _ = finishing.requestStop()
        let onFinishing = finishing.requestPause()
        #expect(onFinishing == .unchanged)

        finishing.finishCompleted()
        let onFinished = finishing.requestPause()
        let resumeFinished = finishing.requestResume()
        #expect(onFinished == .unchanged)
        #expect(resumeFinished == .unchanged)
        #expect(finishing.phase == .finished)
    }

    @Test func aPauseDoesNotChangeWhoGetsTheResult() {
        var (lifecycle, attempt) = recording()
        _ = lifecycle.requestPause()
        _ = lifecycle.requestEnd(.diskNearlyFull, attempt: attempt)
        let handler = lifecycle.claimResult()
        let second = lifecycle.claimResult()
        #expect(handler)
        #expect(!second)
    }
}

@Suite("Screen recording: the screen going dark")
struct ScreenDarknessTests {
    @Test func theDisplaySleepingAndWakingIsAStretch() {
        var darkness = ScreenDarkness()
        darkness.note(.displaysSlept, at: 100)
        #expect(darkness.isDark)
        darkness.note(.displaysWoke, at: 160)
        #expect(!darkness.isDark)
        #expect(darkness.darkSeconds(since: 0, until: 300) == 60)
    }

    @Test func lockingAndUnlockingIsAStretch() {
        var darkness = ScreenDarkness()
        darkness.note(.locked, at: 50)
        darkness.note(.unlocked, at: 80)
        #expect(darkness.darkSeconds(since: 0, until: 300) == 30)
    }

    @Test func aDisplayThatSleptWhileLockedIsOneStretchUntilBothAreOver() {
        var darkness = ScreenDarkness()
        darkness.note(.locked, at: 100)
        darkness.note(.displaysSlept, at: 160)
        darkness.note(.displaysWoke, at: 400)
        #expect(darkness.isDark, "the display is awake and the lock screen is still up")
        darkness.note(.unlocked, at: 430)
        #expect(!darkness.isDark)
        #expect(darkness.darkSeconds(since: 0, until: 1_000) == 330, "from the lock to the unlock, once")
    }

    @Test func unlockingWhileTheDisplayIsStillAsleepKeepsItDark() {
        var darkness = ScreenDarkness()
        darkness.note(.displaysSlept, at: 10)
        darkness.note(.locked, at: 20)
        darkness.note(.unlocked, at: 30)
        #expect(darkness.isDark)
        darkness.note(.displaysWoke, at: 50)
        #expect(darkness.darkSeconds(since: 0, until: 100) == 40)
    }

    @Test func sayingTheSameThingTwiceOrWakingWhatNeverSleptChangesNothing() {
        var darkness = ScreenDarkness()
        darkness.note(.displaysWoke, at: 5)
        darkness.note(.unlocked, at: 6)
        #expect(darkness.darkSeconds(since: 0, until: 100) == 0)
        darkness.note(.locked, at: 10)
        darkness.note(.locked, at: 20)
        darkness.note(.unlocked, at: 40)
        #expect(darkness.darkSeconds(since: 0, until: 100) == 30, "from the first lock")
    }

    @Test func aStretchStillGoingOnCountsUntilTheEnd() {
        var darkness = ScreenDarkness()
        darkness.note(.displaysSlept, at: 100)
        #expect(darkness.darkSeconds(since: 0, until: 170) == 70)
        #expect(darkness.darkSeconds(since: 0, until: 90) == 0, "it had not begun")
    }

    @Test func onlyThePartInsideTheRecordingCounts() {
        var darkness = ScreenDarkness()
        darkness.note(.locked, at: 50)
        darkness.note(.unlocked, at: 150)
        #expect(darkness.darkSeconds(since: 100, until: 300) == 50, "the recording began in the middle of it")
        #expect(darkness.darkSeconds(since: 0, until: 120) == 70, "and ended in the middle of it")
        #expect(darkness.darkSeconds(since: 200, until: 300) == 0)
    }

    @Test func theTimeAPausedRecordingSpentInTheDarkIsNotInTheFileSoItIsNotCounted() {
        var darkness = ScreenDarkness()
        darkness.note(.locked, at: 100)
        darkness.note(.unlocked, at: 200)
        var pauses = RecordingPauses()
        pauses.pause(at: 120)
        pauses.resume(at: 170)
        #expect(darkness.darkSeconds(since: 0, until: 300, excluding: pauses) == 50, "100 s dark, 50 of them paused")
        // Paused for the whole of it: nothing in the file was dark.
        var whole = RecordingPauses()
        whole.pause(at: 90)
        whole.resume(at: 210)
        #expect(darkness.darkSeconds(since: 0, until: 300, excluding: whole) == 0)
        // A pause still going on counts as paused until the end.
        var open = RecordingPauses()
        open.pause(at: 150)
        #expect(darkness.darkSeconds(since: 0, until: 300, excluding: open) == 50)
    }

    @Test func severalStretchesAddUp() {
        var darkness = ScreenDarkness()
        darkness.note(.displaysSlept, at: 10)
        darkness.note(.displaysWoke, at: 25)
        darkness.note(.locked, at: 100)
        darkness.note(.unlocked, at: 160)
        #expect(darkness.darkSeconds(since: 0, until: 1_000) == 75)
    }

    @Test func aStretchThatIsTooShortIsNotWorthASentenceAndALongOneIs() {
        #expect(ScreenDarkness.sentence(forDarkSeconds: 0) == nil)
        #expect(ScreenDarkness.sentence(forDarkSeconds: ScreenDarkness.noticeThreshold - 0.5) == nil)
        #expect(ScreenDarkness.sentence(forDarkSeconds: ScreenDarkness.noticeThreshold) != nil)
        #expect(ScreenDarkness.sentence(forDarkSeconds: 130) != nil)
        #expect(ScreenDarkness.sentence(forDarkSeconds: .nan) == nil)
    }

    @Test func theSentenceSaysHowLongInWordsAPersonReadsOffATimeline() {
        #expect(ScreenDarkness.words(40) == "40 s")
        #expect(ScreenDarkness.words(130) == "2 min 10 s")
        #expect(ScreenDarkness.words(120) == "2 min")
        #expect(ScreenDarkness.words(59.6) == "1 min", "rounded to the second first, so never 60 s")
        #expect(ScreenDarkness.sentence(forDarkSeconds: 130)?.contains("2 min 10 s") == true)
    }

    @Test func theSentenceClaimsOnlyWhatIsKnownAboutAStretchNobodyLookedAt() throws {
        let sentence = try #require(ScreenDarkness.sentence(forDarkSeconds: 130))
        // What is known: how long, and that macOS sends no new pictures. What the file holds for it, and
        // how much sound macOS went on delivering, is not, so the sentence says "may".
        #expect(sentence.contains("2 min 10 s"))
        #expect(sentence.contains("no new pictures"))
        #expect(sentence.contains("may show a still picture"))
        #expect(sentence.contains("some sound may be missing"))
        #expect(!sentence.contains("shows the last picture"))
        #expect(!sentence.contains("has only the sound"))
    }

    @Test func eventsWithATimeThatIsNotANumberAreIgnored() {
        var darkness = ScreenDarkness()
        darkness.note(.locked, at: .nan)
        #expect(!darkness.isDark)
    }
}

@Suite("Screen recording: what the result says about pauses and a dark screen")
struct PauseResultTests {
    /// A result whose pauses are the spans given, in seconds on the capture clock, the first picture being at 1000.
    private func result(
        file: URL? = URL(fileURLWithPath: "/tmp/a.mp4"), spans: [(Double, Double?)] = [], dark: TimeInterval = 0
    ) -> ScreenRecordingResult {
        var statistics = ScreenRecordingStatistics()
        statistics.originHostSeconds = 1_000
        var pauses = RecordingPauses()
        for (start, end) in spans {
            pauses.pause(at: 1_000 + start)
            if let end { pauses.resume(at: 1_000 + end) }
        }
        statistics.pauses = pauses
        statistics.pauseCount = pauses.count
        statistics.pausedSeconds = pauses.pausedSeconds(until: 1_000 + 500)
        statistics.screenDarkSeconds = dark
        return ScreenRecordingResult(
            file: file, duration: 60, bytes: 1, size: RecordingPixelSize(width: 100, height: 100),
            systemAudio: .recorded, microphone: .recorded, reason: .stoppedByPerson, statistics: statistics
        )
    }

    @Test func aRecordingNeverPausedSaysNothingAboutPauses() {
        let plain = result()
        #expect(plain.pauseCount == 0)
        #expect(plain.pausedSeconds == 0)
        #expect(plain.pauseSentence == nil)
        #expect(plain.notices.isEmpty)
    }

    @Test func theResultCarriesHowManyPausesAndHowLong() {
        let paused = result(spans: [(10, 40), (60, 100), (200, 255)])
        #expect(paused.pauseCount == 3)
        #expect(paused.pausedSeconds == 125)
        #expect(paused.pauseSentence != nil)
        #expect(result(spans: [(10, 22)]).pauseSentence != nil)
        #expect(result(spans: [(10, 22)]).pauseSentence != result(spans: [(10, 16), (30, 36)]).pauseSentence)
    }

    @Test func aPauseStillGoingOnWhenTheRecordingEndedIsNotCountedBecauseTheFileHasNoCutThere() {
        // The file ends where that pause began: nothing follows it, so nothing is left out of the middle.
        let endedPaused = result(spans: [(10, 20), (50, nil)])
        #expect(endedPaused.pauseCount == 1)
        #expect(endedPaused.pausedSeconds == 10)
        #expect(endedPaused.pauseCount == endedPaused.recordedPauses.count, "the count is of the same pauses the document keeps")
        let onlyOpen = result(spans: [(50, nil)])
        #expect(onlyOpen.pauseCount == 0)
        #expect(onlyOpen.pauseSentence == nil)
    }

    @Test func aPauseThatWasOverBeforeTheFirstPictureIsNotCountedEither() {
        // Paused as it started, and resumed before the first picture: the file begins at the resume.
        let began = result(spans: [(-3, -1), (20, 30)])
        #expect(began.pauseCount == 1)
        #expect(began.pausedSeconds == 10)
    }

    @Test func theCountAndTheLengthAreWhatTheDocumentsSpansAddUpTo() {
        for spans in [[(5.0, 9.0)], [(5.0, 9.0), (12.0, nil)], [(-4.0, 3.0), (8.0, 11.0)], []] as [[(Double, Double?)]] {
            let made = result(spans: spans)
            #expect(made.pauseCount == made.recordedPauses.count)
            #expect(made.pausedSeconds == made.recordedPauses.reduce(0) { $0 + $1.length })
        }
    }

    @Test func aPauseIsNotAWarning() {
        #expect(result(spans: [(10, 200), (300, 500), (600, 700), (800, 900)]).notices.isEmpty, "something the person did is not something to tell them")
    }

    @Test func aDarkScreenIsToldAmongTheNoticesWhenItWasLongEnough() {
        #expect(result(dark: 130).notices.count == 1)
        #expect(result(dark: 3).notices.isEmpty)
    }

    @Test func aDarkScreenIsNotToldForARecordingThatHasNoFile() {
        let none = result(file: nil, dark: 130)
        #expect(!none.notices.contains { $0 == ScreenDarkness.sentence(forDarkSeconds: 130) })
    }

    @Test func soundThatArrivedDuringAPauseIsNotCountedAsLostOrAsMissing() {
        var counters = AudioMixer.SourceCounters()
        counters.framesReceived = 48_000
        counters.framesWhilePaused = 48_000
        // Everything received was in a pause: there was nothing to record, which is not "mostly lost".
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: counters) == .nothingArrived)
        counters.framesReceived = 96_000
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: counters) == .recorded)
        #expect(counters.framesPlaced == 48_000)
        #expect(counters.framesDropped == 0)
    }

    @Test func aMomentOnTheCaptureClockIsPlacedInAFileThatHasThePausesCutOut() {
        var statistics = ScreenRecordingStatistics()
        statistics.originHostSeconds = 1_000
        var pauses = RecordingPauses()
        pauses.pause(at: 1_010)
        pauses.resume(at: 1_025)
        statistics.pauses = pauses
        let recording = ScreenRecordingResult(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), duration: 45, bytes: 1, size: RecordingPixelSize(width: 100, height: 100),
            systemAudio: .recorded, microphone: .recorded, reason: .stoppedByPerson, statistics: statistics
        )
        #expect(recording.fileSeconds(atHostTime: 1_005) == 5)
        #expect(recording.fileSeconds(atHostTime: 1_030) == 15, "after the pause: the 15 s that were cut out are not counted")
        #expect(recording.fileSeconds(atHostTime: 1_015) == 10, "inside a pause: where it began")
        #expect(recording.fileSeconds(atHostTime: 990) == -10, "before the first picture")
        let nothing = ScreenRecordingResult(
            file: nil, duration: 0, bytes: 0, size: RecordingPixelSize(width: 0, height: 0),
            systemAudio: .notRequested, microphone: .notRequested, reason: .stoppedByPerson
        )
        #expect(nothing.fileSeconds(atHostTime: 5) == nil)
    }

    @Test func theKeyframesOfAFileAreKeptInOrder() {
        let keyframes = VideoKeyframes(times: [30, 0, 10, .nan])
        #expect(keyframes.times == [0, 10, 30])
    }
}
