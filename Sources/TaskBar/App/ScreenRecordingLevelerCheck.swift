import Foundation
import TaskBarCore

/// The microphone leveler on synthetic sound, through the mixer the recorder uses: speech-like
/// bursts, a call's audio with its echo in the microphone, and keystrokes. Part of
/// `--screen-mix-check`, because a leveler cannot be judged without a voice and a speaker, and the
/// recorded ones are private.
enum LevelerCheck {
    private static let rate = AudioMixer.sampleRate

    /// Returns how many of the cases failed.
    static func run() -> Int {
        var failures = 0
        print("")
        print("microphone leveler, on synthetic sound (48 kHz, drained every 250 ms as the recorder does):")

        func report(_ name: String, _ detail: String, passes: Bool) {
            if !passes { failures += 1 }
            print("  \(passes ? "ok   " : "WRONG") \(name): \(detail)")
        }

        // 1. A quiet voice in a quiet Mac is raised towards the target, and no further than the cap.
        do {
            let voice = bursts(seconds: 24, level: -30)
            let result = mix(microphone: voice, system: silence(24))
            let after = activeLevel(of: result.mixed, from: 16)
            let before = activeLevel(of: voice, from: 16)
            report(
                "quiet voice", String(format: "%.1f dBFS in, %.1f dBFS out (target %.0f), gain settled at %.1f dB, never above %.0f",
                                      before, after, MicrophoneLeveler.targetDecibels, result.summary.learnedGainDecibels, MicrophoneLeveler.maximumGainDecibels),
                passes: abs(after - MicrophoneLeveler.targetDecibels) < 2 && result.summary.peakAppliedGainDecibels <= MicrophoneLeveler.maximumGainDecibels
            )
        }

        // 2. A voice that is loud enough already is not touched at all.
        do {
            let voice = bursts(seconds: 16, level: -17)
            let result = mix(microphone: voice, system: silence(16))
            let difference = zip(voice, result.mixed).map { abs($0 - $1) }.max() ?? 0
            report("loud voice", "largest difference from what was captured \(difference), gain \(result.summary.peakAppliedGainDecibels) dB", passes: difference == 0)
        }

        // 3. Only the call's echo reaches the microphone, with the delays of a room (40, 75 and 140 ms):
        // nothing is learned, not even from the tail that outlasts the call, and nothing is raised.
        do {
            let call = bursts(seconds: 20, level: -20)
            let echo = roomEcho(of: call)
            let result = mix(microphone: echo, system: call)
            report(
                "echo of a call", "\(String(format: "%.1f", result.summary.speechSeconds)) s of speech learned, largest gain applied \(result.summary.peakAppliedGainDecibels) dB",
                passes: result.summary.speechSeconds == 0 && result.summary.peakAppliedGainDecibels == 0
            )
        }

        // 4. Keystrokes are not speech.
        do {
            let keys = keystrokes(seconds: 20, level: -34)
            let result = mix(microphone: keys, system: silence(20))
            report(
                "keystrokes", "\(String(format: "%.1f", result.summary.speechSeconds)) s of speech learned, largest gain applied \(result.summary.peakAppliedGainDecibels) dB",
                passes: result.summary.speechSeconds == 0 && result.summary.peakAppliedGainDecibels == 0
            )
        }

        // 5. A voice learned in a quiet moment, then a call starts: the gain is gone before its echo arrives.
        do {
            let voice = bursts(seconds: 12, level: -30)
            // A call that begins at once: without the second of room that every `bursts` starts with.
            let call = Array(bursts(seconds: 7, level: -20).dropFirst(rate * 2))
            let echo = roomEcho(of: call)
            var leveler = MicrophoneLeveler()
            _ = leveler.process(voice, system: silence(12))
            let gainBefore = leveler.appliedGainDecibels
            // 40 ms of the call: the first echo has not reached the microphone yet, and the gain is already down.
            let early = rate * 2 / 25
            _ = leveler.process(Array(echo[0..<early]), system: Array(call[0..<early]))
            let gainAfter = leveler.appliedGainDecibels
            let rest = leveler.process(Array(echo[early...]), system: Array(call[early...]))
            // Where the echo is audible: the room's own noise is not part of what is being protected.
            var echoChange: Float = 0
            for (heard, leveled) in zip(echo[early...], rest) where abs(heard) > 0.001 {
                echoChange = max(echoChange, abs(heard - leveled))
            }
            report(
                "a call starts", String(format: "gain %.1f dB while the Mac was quiet, %.1f dB 40 ms into the call; the echo afterwards differs from what was captured by %g",
                                        gainBefore, gainAfter, echoChange),
                passes: gainBefore > 3 && gainAfter == 0 && echoChange == 0
            )
        }
        return failures
    }

    // MARK: Running a case

    private static func mix(microphone: [Float], system: [Float]) -> (mixed: [Float], summary: MicrophoneLeveler.Summary) {
        var mixer = AudioMixer(startTime: 0, leveler: MicrophoneLeveler())
        let frames = microphone.count / 2
        let buffer = rate / 50
        var index = 0
        var mixed: [Float] = []
        var tick = 0
        while index < frames {
            let count = min(buffer, frames - index)
            mixer.add(Array(microphone[(index * 2)..<((index + count) * 2)]), from: .microphone, at: Double(index) / Double(rate))
            mixer.add(Array(system[(index * 2)..<((index + count) * 2)]), from: .system, at: Double(index) / Double(rate))
            index += count
            tick += 1
            if tick.isMultiple(of: 12) { mixed += mixer.drain(upTo: Double(index) / Double(rate)) }
        }
        mixed += mixer.drain(upTo: Double(frames) / Double(rate))
        return (mixed, mixer.leveler?.summary ?? MicrophoneLeveler.Summary())
    }

    // MARK: Synthetic sound

    private static func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(rate)) * 2)
    }

    /// Speech-like: a second of the room alone, then half a second of three tones and a quarter of a second of room noise, over and over.
    /// `level` is the RMS of the tones in dBFS.
    private static func bursts(seconds: Double, level: Float) -> [Float] {
        let frames = Int(seconds * Double(rate))
        // Three tones of one amplitude have an RMS of that amplitude times the square root of 3/2.
        let amplitude = Float(pow(10, Double(level) / 20)) / Float(1.5).squareRoot()
        var generator = Noise(seed: 7)
        var samples = [Float](repeating: 0, count: frames * 2)
        let period = Int(0.75 * Double(rate))
        for frame in 0..<frames {
            let phase = Double(frame) / Double(rate)
            var value: Float = 0
            if frame >= rate, (frame - rate) % period < period * 2 / 3 {
                value = amplitude * Float(sin(2 * .pi * 180 * phase) + sin(2 * .pi * 540 * phase) + sin(2 * .pi * 1_300 * phase))
            }
            value += generator.next() * 0.0003
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        return samples
    }

    /// 25 ms of noise every 300 ms.
    private static func keystrokes(seconds: Double, level: Float) -> [Float] {
        let frames = Int(seconds * Double(rate))
        var generator = Noise(seed: 11)
        let amplitude = Float(pow(10, Double(level) / 20)) * Float(3).squareRoot()
        var samples = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let isKey = frame % (rate * 3 / 10) < rate / 40
            let value = (isKey ? generator.next() * amplitude : 0) + generator.next() * 0.0003
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        return samples
    }

    private static func delayed(_ samples: [Float], byFrames frames: Int) -> [Float] {
        [Float](repeating: 0, count: frames * 2) + samples.dropLast(frames * 2)
    }

    /// What a microphone hears of the Mac's speakers: three taps at 40, 75 and 140 ms, 22 dB under the call.
    private static func roomEcho(of call: [Float]) -> [Float] {
        let taps: [(frames: Int, weight: Float)] = [(1_920, 1), (3_600, 0.5), (6_720, 0.3)]
        var echo = [Float](repeating: 0, count: call.count)
        for tap in taps {
            let shifted = delayed(call, byFrames: tap.frames)
            for index in echo.indices { echo[index] += shifted[index] * tap.weight * 0.08 }
        }
        return echo
    }

    /// RMS, in dBFS, of the 10 ms blocks above -48 dBFS from `start` seconds on.
    private static func activeLevel(of samples: [Float], from start: Double) -> Float {
        let block = rate / 100 * 2
        var energy = 0.0
        var count = 0
        var index = Int(start * Double(rate)) * 2
        while index + block <= samples.count {
            var sum = 0.0
            for position in index..<(index + block) { sum += Double(samples[position] * samples[position]) }
            if sum / Double(block) > pow(10, -4.8) {
                energy += sum
                count += block
            }
            index += block
        }
        return count > 0 ? Float(10 * log10(energy / Double(count))) : -120
    }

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
