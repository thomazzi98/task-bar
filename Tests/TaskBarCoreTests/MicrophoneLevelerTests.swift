import Foundation
import Testing
@testable import TaskBarCore

@Suite("Microphone leveler")
struct MicrophoneLevelerTests {
    private let rate = 48_000

    // MARK: Synthetic sound

    private func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(rate)) * 2)
    }

    /// Speech-like: after a second of the room alone, 0.5 s of three tones whose RMS is `level` dBFS, then 0.25 s of silence, over and
    /// over, on top of a room noise of `noise` dBFS RMS.
    private func bursts(_ seconds: Double, level: Float, noise: Float = -70, seed: UInt64 = 1) -> [Float] {
        let frames = Int(seconds * Double(rate))
        let amplitude = Float(pow(10, Double(level) / 20)) / Float(1.5).squareRoot()
        let period = rate * 3 / 4
        var random = Noise(seed: seed)
        let noiseAmplitude = Float(pow(10, Double(noise) / 20)) * Float(3).squareRoot()
        var samples = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let time = Double(frame) / Double(rate)
            var value = random.next() * noiseAmplitude
            if frame >= rate, (frame - rate) % period < period * 2 / 3 {
                value += amplitude * Float(sin(2 * .pi * 180 * time) + sin(2 * .pi * 540 * time) + sin(2 * .pi * 1_300 * time))
            }
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        return samples
    }

    /// A steady tone at `level` dBFS RMS: a call that never pauses.
    private func tone(_ seconds: Double, level: Float) -> [Float] {
        let frames = Int(seconds * Double(rate))
        let amplitude = Float(pow(10, Double(level) / 20)) * Float(2).squareRoot()
        var samples = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let value = amplitude * Float(sin(2 * .pi * 440 * Double(frame) / Double(rate)))
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        return samples
    }

    /// 25 ms of noise at `level` dBFS RMS every 300 ms.
    private func keystrokes(_ seconds: Double, level: Float) -> [Float] {
        let frames = Int(seconds * Double(rate))
        var random = Noise(seed: 5)
        let amplitude = Float(pow(10, Double(level) / 20)) * Float(3).squareRoot()
        var samples = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames where frame % (rate * 3 / 10) < rate / 40 {
            let value = random.next() * amplitude
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        return samples
    }

    /// What a microphone hears of the Mac's speakers: three taps at 40, 75 and 140 ms, 22 dB under the call.
    private func echo(of call: [Float]) -> [Float] {
        var result = [Float](repeating: 0, count: call.count)
        for (frames, weight) in [(1_920, Float(1)), (3_600, 0.5), (6_720, 0.3)] {
            for index in (frames * 2)..<call.count {
                result[index] += call[index - frames * 2] * weight * 0.08
            }
        }
        return result
    }

    private func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0.0) { $0 + Double($1 * $1) }
        return Float((sum / Double(samples.count)).squareRoot())
    }

    private func decibels(_ linear: Float) -> Float { 20 * log10(max(linear, 1e-9)) }

    /// RMS in dBFS of the 10 ms blocks above -48 dBFS, from `start` seconds on: the level of speech.
    private func speechLevel(of samples: [Float], from start: Double) -> Float {
        let block = rate / 100 * 2
        var energy = 0.0
        var counted = 0
        var index = Int(start * Double(rate)) * 2
        while index + block <= samples.count {
            let level = rms(samples[index..<(index + block)])
            if decibels(level) > -48 {
                energy += Double(level * level) * Double(block)
                counted += block
            }
            index += block
        }
        return counted > 0 ? Float(10 * log10(energy / Double(counted))) : -120
    }

    // MARK: Raising

    @Test func quietSpeechInAQuietMacIsRaisedTowardsTheTarget() {
        var leveler = MicrophoneLeveler()
        let voice = bursts(20, level: -30)
        let output = leveler.process(voice, system: silence(20))

        let before = speechLevel(of: voice, from: 14)
        let after = speechLevel(of: output, from: 14)
        #expect(abs(before - -30) < 0.5)
        #expect(abs(after - MicrophoneLeveler.targetDecibels) < 1.5, "raised to about \(MicrophoneLeveler.targetDecibels), got \(after)")
        #expect(leveler.learnedGainDecibels > 6 && leveler.learnedGainDecibels <= MicrophoneLeveler.maximumGainDecibels)
    }

    @Test func theLevelItReportsIsTheLevelOfTheSpeechBeforeAndAfter() throws {
        var leveler = MicrophoneLeveler()
        _ = leveler.process(bursts(20, level: -30), system: silence(20))
        let summary = leveler.summary

        #expect(summary.speechSeconds > 5)
        let before = try #require(summary.speechLevelBeforeDecibels)
        let after = try #require(summary.speechLevelAfterDecibels)
        #expect(abs(before - -30) < 0.5)
        // The gain was still rising for the first seconds, so the average is between the two ends.
        #expect(after > before + 3)
        #expect(after < MicrophoneLeveler.targetDecibels + 1)
    }

    @Test func aMicrophoneThatIsLoudEnoughIsNotTouchedAtAll() {
        var leveler = MicrophoneLeveler()
        let voice = bursts(8, level: -17)
        let output = leveler.process(voice, system: silence(8))

        #expect(output == voice)
        #expect(leveler.summary.peakAppliedGainDecibels == 0)
        #expect(leveler.learnedGainDecibels == 0)
    }

    @Test func theMicrophoneIsNeverAttenuated() {
        // Quiet, ordinary and hot speech, with and without a call playing: below the limiter's knee
        // no sample is ever made smaller.
        let call = bursts(3, level: -20, seed: 9)
        for level: Float in [-40, -30, -12, -6] {
            for system in [silence(3), call] {
                var leveler = MicrophoneLeveler()
                let voice = bursts(3, level: level)
                let output = leveler.process(voice, system: system)
                for index in voice.indices where abs(voice[index]) <= MicrophoneLeveler.limiterKnee {
                    #expect(abs(output[index]) >= abs(voice[index]))
                    #expect(output[index] * voice[index] >= 0, "the sign is kept")
                }
                #expect(leveler.learnedGainDecibels >= 0 && leveler.appliedGainDecibels >= 0)
            }
        }
    }

    @Test func theGainIsNeverMoreThanTheMostItMayDo() {
        var leveler = MicrophoneLeveler()
        // Just above the level a voice is told from the room: it would need 24 dB.
        _ = leveler.process(bursts(16, level: -46), system: silence(16))
        let summary = leveler.summary

        #expect(summary.peakAppliedGainDecibels <= MicrophoneLeveler.maximumGainDecibels)
        #expect(summary.learnedGainDecibels > MicrophoneLeveler.maximumGainDecibels - 1)
        #expect(summary.hitCap)
        #expect(summary.cappedFraction > 0.9)
    }

    @Test func aNoisyRoomIsNotTurnedUpAsMuchAsAQuietOne() {
        var quiet = MicrophoneLeveler()
        _ = quiet.process(bursts(16, level: -38, noise: -70), system: silence(16))

        var noisy = MicrophoneLeveler()
        _ = noisy.process(bursts(16, level: -38, noise: -52), system: silence(16))

        // The room's noise may not be brought above -48 dBFS: about 4 dB of room at -52.
        #expect(noisy.learnedGainDecibels <= 5)
        #expect(noisy.learnedGainDecibels < quiet.learnedGainDecibels - 4)
        #expect(noisy.summary.hitCap)
    }

    @Test func aRoomWhoseNoiseComesAndGoesIsJudgedByItsAverageAndNotByItsQuietestMoment() {
        // One block in four is almost silent, so the quietest block says -85 dBFS, while the room
        // that a boost would raise is at about -51 on average.
        let speech = bursts(16, level: -38, noise: -95)
        var random = Noise(seed: 3)
        var room = [Float](repeating: 0, count: speech.count)
        let amplitude = Float(pow(10, -50.0 / 20)) * Float(3).squareRoot()
        for frame in 0..<(speech.count / 2) where (frame / 480) % 4 != 3 {
            let value = random.next() * amplitude
            room[frame * 2] = value
            room[frame * 2 + 1] = value
        }
        let heard = zip(speech, room).map { $0 + $1 }

        var leveler = MicrophoneLeveler()
        _ = leveler.process(heard, system: silence(16))
        // About 3 dB: the room may not be brought above -48 dBFS. By its quietest block it would have been 12.
        #expect(leveler.learnedGainDecibels > 0, "the voice is still raised")
        #expect(leveler.learnedGainDecibels <= 4, "got \(leveler.learnedGainDecibels)")
    }

    // MARK: Not raising what is not the person

    @Test func whileTheMacIsPlayingTheGainIsOneAndTheMicrophoneIsAsCaptured() {
        var leveler = MicrophoneLeveler()
        _ = leveler.process(bursts(20, level: -30), system: silence(20))
        #expect(leveler.appliedGainDecibels > 5, "something was learned and is being applied")

        let call = tone(2, level: -20)
        let microphone = bursts(2, level: -30, seed: 4)
        let output = leveler.process(microphone, system: call)

        #expect(leveler.appliedGainDecibels == 0)
        // 40 ms later nothing is changed any more.
        let settled = (rate * 4 / 100) * 2
        #expect(Array(output[settled...]) == Array(microphone[settled...]))
    }

    @Test func theGainFallsToOneWithinAboutThirtyMillisecondsOfTheMacBecomingActive() {
        var leveler = MicrophoneLeveler()
        _ = leveler.process(bursts(20, level: -30), system: silence(20))
        let learned = leveler.appliedGainDecibels
        #expect(learned > 5 && learned <= 12)

        // The first 10 ms block measures the call; three more take the gain from 12 dB to nothing.
        let blocks = rate / 100 * 2 * 4
        _ = leveler.process(Array(bursts(1, level: -30)[0..<blocks]), system: Array(tone(1, level: -20)[0..<blocks]))
        #expect(leveler.appliedGainDecibels == 0)
    }

    @Test func theGainComesBackSlowlyOnceTheMacHasBeenQuietForAWhile() {
        var leveler = MicrophoneLeveler()
        let voice = bursts(20, level: -30)
        _ = leveler.process(voice, system: silence(20))
        let learned = leveler.appliedGainDecibels
        _ = leveler.process(bursts(1, level: -30), system: tone(1, level: -20))
        #expect(leveler.appliedGainDecibels == 0)

        // Quiet again: nothing for 250 ms, then up over 250 ms.
        _ = leveler.process(silence(0.2), system: silence(0.2))
        #expect(leveler.appliedGainDecibels == 0)
        _ = leveler.process(silence(0.15), system: silence(0.15))
        #expect(leveler.appliedGainDecibels > 0 && leveler.appliedGainDecibels < learned)
        _ = leveler.process(silence(0.5), system: silence(0.5))
        #expect(abs(leveler.appliedGainDecibels - learned) < 0.01)
    }

    @Test func aMicrophoneThatOnlyHearsTheEchoOfACallLearnsNothing() {
        let call = bursts(20, level: -20, seed: 9)
        let heard = echo(of: call)
        var leveler = MicrophoneLeveler()
        let output = leveler.process(heard, system: call)

        // The echo is above -48 dBFS, so it could pass for a voice, and each burst of it outlasts the
        // call by the delay of the room.
        #expect(speechLevel(of: heard, from: 2) > -46, "the echo is loud enough to be mistaken for speech")
        #expect(leveler.summary.speechSeconds == 0)
        #expect(leveler.learnedGainDecibels == 0)
        #expect(leveler.summary.peakAppliedGainDecibels == 0)
        #expect(output == heard)
    }

    @Test func shortClicksDoNotTeachItWhatSpeechIs() {
        var leveler = MicrophoneLeveler()
        let keys = keystrokes(20, level: -34)
        let output = leveler.process(keys, system: silence(20))

        #expect(leveler.summary.speechSeconds == 0)
        #expect(leveler.summary.peakAppliedGainDecibels == 0)
        #expect(output == keys)
    }

    @Test func keystrokesBeforeAnySpeechDoNotMakeTheVoiceLoudLater() {
        // Clicks first, then a quiet voice: the clicks are not in what it learned.
        var leveler = MicrophoneLeveler()
        _ = leveler.process(keystrokes(6, level: -30), system: silence(6))
        #expect(leveler.learnedGainDecibels == 0)
        _ = leveler.process(bursts(20, level: -30), system: silence(20))
        let summary = leveler.summary
        #expect(abs((summary.speechLevelBeforeDecibels ?? 0) - -30) < 0.6, "only the voice was learned from")
    }

    @Test func aMicrophoneThatSaysNothingLearnsNothing() {
        var leveler = MicrophoneLeveler()
        let output = leveler.process(silence(5), system: silence(5))
        #expect(output == silence(5))
        #expect(leveler.summary == MicrophoneLeveler.Summary())
    }

    // MARK: The same however it is cut

    @Test func processingInPiecesGivesExactlyWhatProcessingAtOnceGives() {
        let voice = bursts(14, level: -31, seed: 2)
        // A call in the middle, so that the side chain changes things.
        var call = silence(14)
        let first = rate * 6 * 2
        let last = rate * 8 * 2
        for index in first..<last { call[index] = voice[index] * 0.5 + 0.1 * sin(Float(index) * 0.05) }

        var once = MicrophoneLeveler()
        let whole = once.process(voice, system: call)

        var steps = MicrophoneLeveler()
        var pieces: [Float] = []
        var start = 0
        // Frame counts that fall inside, across and exactly on the 480-frame blocks.
        for frames in [1, 479, 480, 481, 777, 4_800, 3, 12_345, 959, 1] {
            let end = min(start + frames * 2, voice.count)
            pieces += steps.process(Array(voice[start..<end]), system: Array(call[start..<end]))
            start = end
        }
        while start < voice.count {
            let end = min(start + 7_777 * 2, voice.count)
            pieces += steps.process(Array(voice[start..<end]), system: Array(call[start..<end]))
            start = end
        }

        #expect(pieces == whole)
        #expect(steps.summary == once.summary)
        #expect(steps.appliedGainDecibels == once.appliedGainDecibels)
    }

    // MARK: The limiter and corrupt input

    @Test func theSoftLimiterLeavesQuietSoundAloneAndNeverReachesFullScale() {
        #expect(MicrophoneLeveler.softLimit(0) == 0)
        #expect(MicrophoneLeveler.softLimit(0.5) == 0.5)
        #expect(MicrophoneLeveler.softLimit(-0.7) == -0.7)
        var previous: Float = 0
        for step in 0...600 {
            let limited = MicrophoneLeveler.softLimit(Float(step) / 100)
            #expect(limited >= previous)
            #expect(limited <= 1)
            previous = limited
        }
        #expect(MicrophoneLeveler.softLimit(-5) == -MicrophoneLeveler.softLimit(5))
    }

    @Test func whatWasRaisedIsKeptFromReachingFullScale() {
        var leveler = MicrophoneLeveler()
        _ = leveler.process(bursts(16, level: -46), system: silence(16))
        #expect(leveler.appliedGainDecibels > 10)

        // A peak of 0.69 raised by 12 dB is 2.7 before limiting.
        let loud = [Float](repeating: 0.69, count: 960)
        let output = leveler.process(loud, system: silence(0.01))
        #expect(output.allSatisfy { $0 > 0.69 && $0 <= 1 })
    }

    @Test func aCorruptSampleIsSilenceAndDoesNotPoisonTheLevel() {
        var leveler = MicrophoneLeveler()
        var samples = bursts(1, level: -30)
        samples[100] = .nan
        samples[101] = .infinity
        let output = leveler.process(samples, system: silence(1))
        #expect(output.allSatisfy { $0.isFinite })
        #expect(output[100] == 0 && output[101] == 0)
        #expect(leveler.learnedGainDecibels.isFinite)
    }

    @Test func aSystemLaneShorterThanTheMicrophoneCountsAsSilentForTheRest() {
        var leveler = MicrophoneLeveler()
        let output = leveler.process(bursts(2, level: -30), system: [])
        #expect(output.count == rate * 2 * 2)
    }

    @Test func aHalfFrameAtTheEndIsIgnored() {
        var leveler = MicrophoneLeveler()
        #expect(leveler.process([0.1, 0.1, 0.1], system: []).count == 2)
        #expect(leveler.process([], system: []).isEmpty)
    }

    // MARK: What is said

    @Test func aVoiceThatStaysVeryQuietEvenAfterTheMostItMayDoIsToldToCheckTheInputVolume() {
        var leveler = MicrophoneLeveler()
        _ = leveler.process(bursts(16, level: -46), system: silence(16))
        let summary = leveler.summary
        #expect(summary.voiceIsVeryQuiet)
        #expect(summary.veryQuietSentence?.contains("Input volume") == true)
    }

    @Test func aVoiceThatTheBoostBroughtUpToTheTargetIsNotToldAnything() {
        var leveler = MicrophoneLeveler()
        _ = leveler.process(bursts(20, level: -30), system: silence(20))
        #expect(!leveler.summary.voiceIsVeryQuiet)
        #expect(leveler.summary.veryQuietSentence == nil)
    }

    @Test func nothingIsSaidToSomeoneWhoSimplyDidNotSpeak() {
        // The microphone only has the room, and a few keys.
        var leveler = MicrophoneLeveler()
        _ = leveler.process(keystrokes(20, level: -34), system: silence(20))
        #expect(leveler.summary.veryQuietSentence == nil)
        #expect(MicrophoneLeveler.Summary().veryQuietSentence == nil)

        // Nor is anything said about a handful of seconds of whispering: too little to judge.
        let whisper = MicrophoneLeveler.Summary(
            speechSeconds: 1, speechLevelBeforeDecibels: -55, speechLevelAfterDecibels: -43, learnedGainDecibels: 12,
            peakAppliedGainDecibels: 12, cappedFraction: 1
        )
        #expect(!whisper.hitCap)
        #expect(whisper.veryQuietSentence == nil)
    }

    // MARK: Noise

    /// A small deterministic noise source in [-1, 1].
    private struct Noise {
        private var state: UInt64

        init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

        mutating func next() -> Float {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Float(Double(state >> 11) / Double(1 << 53)) * 2 - 1
        }
    }
}
