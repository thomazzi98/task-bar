import Foundation
import Testing
@testable import TaskBarCore

@Suite("Audio mixer: leveler and ceiling")
struct AudioMixerLevelerTests {
    private let start = 1_000.0
    private let rate = 48_000

    private func at(_ frame: Int) -> TimeInterval { start + Double(frame) / Double(rate) }

    private func steady(_ value: Float, frames: Int) -> [Float] {
        [Float](repeating: value, count: frames * 2)
    }

    /// Frames `from` up to `to` of a speech-like signal: a tone at `level` dBFS RMS that is on for
    /// 0.5 s and off for 0.25 s, over the faint noise of a room (about -70 dBFS).
    private func voice(level: Float, from: Int, to: Int) -> [Float] {
        let amplitude = Float(pow(10, Double(level) / 20)) * Float(2).squareRoot()
        let period = rate * 3 / 4
        var state: UInt64 = 0x2545_F491_4F6C_DD1D
        var samples: [Float] = []
        samples.reserveCapacity((to - from) * 2)
        for frame in from..<to {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            let room = (Float(Double(state >> 11) / Double(1 << 53)) * 2 - 1) * 0.0005
            let tone = frame >= rate && (frame - rate) % period < period * 2 / 3 ? amplitude * Float(sin(2 * .pi * 300 * Double(frame) / Double(rate))) : 0
            samples.append(tone + room)
            samples.append(tone + room)
        }
        return samples
    }

    // MARK: Ceiling

    @Test func theMixedTrackNeverGoesAboveTheCeiling() {
        #expect(AudioMixer.ceiling <= 0.97)
        for value in [0.9, 0.95, 1.0, 1.5, 4, 100, 1e9] as [Float] {
            #expect(AudioMixer.limit(value) <= AudioMixer.ceiling)
            #expect(AudioMixer.limit(-value) >= -AudioMixer.ceiling)
        }
        var mixer = AudioMixer(startTime: start)
        mixer.add(steady(0.95, frames: 480), from: .system, at: at(0))
        mixer.add(steady(0.95, frames: 480), from: .microphone, at: at(0))
        let track = mixer.drain(upTo: at(480))
        #expect(track.allSatisfy { abs($0) <= AudioMixer.ceiling })
        #expect(mixer.mixedPeak <= AudioMixer.ceiling)
    }

    @Test func quietSoundIsStillUntouchedUpToTheKnee() {
        #expect(AudioMixer.limit(0.9) == 0.9)
        #expect(AudioMixer.limit(-0.9) == -0.9)
        #expect(AudioMixer.limit(0.2) == 0.2)
    }

    // MARK: Without a leveler

    @Test func withoutALevelerTheMicrophoneIsMixedAsCaptured() {
        var mixer = AudioMixer(startTime: start)
        mixer.add(steady(0.1, frames: 4_800), from: .microphone, at: at(0))
        #expect(mixer.leveler == nil)
        #expect(mixer.drain(upTo: at(4_800)).allSatisfy { $0 == 0.1 })
    }

    // MARK: With a leveler

    @Test func aQuietMicrophoneIsRaisedAsItIsDrained() {
        var mixer = AudioMixer(startTime: start, leveler: MicrophoneLeveler())
        let frames = rate * 20
        let microphone = voice(level: -30, from: 0, to: frames)
        var index = 0
        var mixed: [Float] = []
        while index < frames {
            let count = min(480, frames - index)
            mixer.add(Array(microphone[(index * 2)..<((index + count) * 2)]), from: .microphone, at: at(index))
            index += count
            if index % (480 * 12) == 0 { mixed += mixer.drain(upTo: at(index)) }
        }
        mixed += mixer.drain(upTo: at(frames))

        func level(_ samples: ArraySlice<Float>) -> Float {
            Float(10 * log10(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count)))
        }
        // A 0.5 s burst near the end, once the gain has settled, against the same burst as captured.
        let burst = (rate * 17)..<(rate * 17 + rate / 2)
        let raised = level(mixed[(burst.lowerBound * 2)..<(burst.upperBound * 2)])
        let captured = level(microphone[(burst.lowerBound * 2)..<(burst.upperBound * 2)])
        #expect(raised > captured + 6)
        #expect((mixer.leveler?.summary.speechSeconds ?? 0) > 5)
        #expect(mixer.counters[.microphone]?.framesLate == 0)
    }

    @Test func theLevelerSeesTheMacsAudioOverTheSameStretchOfTime() {
        // The microphone hears only what the Mac plays: it must not be raised, at any point.
        var mixer = AudioMixer(startTime: start, leveler: MicrophoneLeveler())
        let frames = rate * 5
        let call = voice(level: -20, from: 0, to: frames)
        let echo = call.map { $0 * 0.08 }
        mixer.add(call, from: .system, at: at(0))
        mixer.add(echo, from: .microphone, at: at(0))
        let mixed = mixer.drain(upTo: at(frames))

        var expected = AudioMixer(startTime: start)
        expected.add(call, from: .system, at: at(0))
        expected.add(echo, from: .microphone, at: at(0))
        #expect(mixed == expected.drain(upTo: at(frames)))
        #expect(mixer.leveler?.summary.peakAppliedGainDecibels == 0)
    }

    @Test func aMicrophoneThatIsLateKeepsTheLevelersClockOnTheTrack() {
        // Nothing from the microphone for the first seconds: the leveler still advances with the track.
        var mixer = AudioMixer(startTime: start, leveler: MicrophoneLeveler())
        _ = mixer.drain(upTo: at(rate * 5))
        mixer.add(voice(level: -30, from: rate * 5, to: rate * 6), from: .microphone, at: at(rate * 5))
        let track = mixer.drain(upTo: at(rate * 6))
        #expect(track.count == rate * 2)
        #expect(mixer.duration == 6)
    }

    @Test func drainingInStepsWithALevelerGivesTheSameTrackAsDrainingOnce() {
        func place(into mixer: inout AudioMixer) {
            let frames = rate * 8
            mixer.add(voice(level: -31, from: 0, to: frames), from: .microphone, at: at(0))
            mixer.add(voice(level: -22, from: rate * 3, to: rate * 4), from: .system, at: at(rate * 3))
        }
        var once = AudioMixer(startTime: start, leveler: MicrophoneLeveler())
        place(into: &once)
        let whole = once.drain(upTo: at(rate * 8))

        var steps = AudioMixer(startTime: start, leveler: MicrophoneLeveler())
        place(into: &steps)
        var pieces: [Float] = []
        for boundary in [1, 479, 4_800, 4_801, 100_000, 100_333, 288_000, 383_999, rate * 8] {
            pieces += steps.drain(upTo: at(boundary))
        }
        #expect(pieces == whole)
        #expect(steps.leveler?.summary == once.leveler?.summary)
    }
}
