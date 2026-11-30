import Foundation

/// Brings a microphone that is too quiet up to where it can be heard next to the Mac's audio,
/// without ever raising the speaker echo.
///
/// On the built-in microphone at its default input volume, speech comes out well under the level of
/// a call, so a recording made with both has a quiet voice. A plain gain, or an automatic gain
/// control, is the wrong fix: with the Mac's speakers on, the microphone also hears the call, and
/// every decibel that raises the voice raises that echo by the same amount. So this listens to the
/// microphone only while the Mac is quiet, which is when what it hears can only be the person, and
/// it applies what it learned only while the Mac stays quiet:
///
/// - It learns the level of speech from blocks in which the Mac's audio is below -50 dBFS (and has
///   been below -45 for 250 ms, so the tail of a call's echo is not taken for a voice) and the
///   microphone is clearly above its own noise, for at least 150 ms in a row, so a keystroke is not
///   taken for a voice.
/// - It never attenuates. The gain is between 0 and 12 dB, and less in a noisy room, where raising
///   the voice raises the room as much.
/// - The learned gain falls fast and rises slowly, so it follows the voice and never pumps within a
///   sentence. It is applied once the Mac has been quiet for 250 ms, and drops to 0 dB within about
///   30 ms of the Mac's audio becoming active.
/// - A soft limiter keeps what was raised from reaching the sum at full scale.
///
/// Works on blocks of 10 ms aligned to the track and carries its state across calls, and a block's
/// gain is decided from the blocks before it, so processing in pieces gives exactly the samples that
/// processing at once does. Nothing here reads a clock.
public struct MicrophoneLeveler: Sendable {
    /// 10 ms at 48 kHz: the unit everything is measured and changed in.
    public static let blockFrames = 480
    static let blockSeconds = Double(blockFrames) / Double(AudioMixer.sampleRate)

    /// Where speech is brought to, as RMS of its active blocks.
    public static let targetDecibels: Float = -22
    /// The most the microphone is ever raised.
    public static let maximumGainDecibels: Float = 12
    /// After the gain, the room's own noise may not be raised above this.
    static let noiseCeilingDecibels: Float = -48

    // What counts as the Mac being quiet, and as it being active, as mean squares (dBFS / 10).
    static let learningSystemLimit = decibelsToPower(-50)
    static let activeSystemLimit = decibelsToPower(-45)
    /// The microphone must be above this, and above three times its tracked noise, to be speech.
    static let minimumSpeech = decibelsToPower(-48)
    /// Below this a block has no microphone signal in it: the floor is not learned from it.
    static let minimumNoiseFloor = decibelsToPower(-90)
    /// Blocks of speech in a row before any of it is learned: 150 ms.
    static let sustainedBlocks = 15
    /// Quiet blocks before the gain is applied: 250 ms.
    static let holdBlocks = 25
    /// The noise floor rises this much per block, 0.4 dB per second, and drops at once.
    static let floorRise = decibelsToPower(0.4 * blockSeconds)

    static let levelSeconds = 1.5
    /// The room's average follows a quieter room within a second and a louder one within five, so what
    /// the first blocks of a recording happened to hold (the person already speaking) is forgotten fast.
    static let roomFallSeconds = 1.0
    static let roomRiseSeconds = 5.0
    static let learnedFallSeconds = 0.08
    static let learnedRiseSeconds = 1.5
    /// How far the applied gain may move in one block: 12 dB down in 30 ms, 12 dB up in 250 ms.
    static let fallPerBlock: Float = 12 / 0.03 * Float(blockSeconds)
    static let risePerBlock: Float = 12 / 0.25 * Float(blockSeconds)

    /// Where the soft limiter starts to bend the microphone, and where it ends up at most.
    static let limiterKnee: Float = 0.7
    static let limiterCeiling: Float = 1.0

    /// What a recording's microphone did, for the report and for telling the person.
    public struct Summary: Equatable, Sendable {
        /// Speech heard while the Mac was quiet, which is all the leveler learns from.
        public var speechSeconds: TimeInterval
        /// RMS of the microphone over that speech, before and after the gain, or nil when none was heard.
        public var speechLevelBeforeDecibels: Float?
        public var speechLevelAfterDecibels: Float?
        /// Where the learned gain stood when the recording ended, and the largest gain actually applied.
        public var learnedGainDecibels: Float
        public var peakAppliedGainDecibels: Float
        /// The share of the speech blocks in which the gain wanted was more than it was allowed.
        public var cappedFraction: Double

        public init(
            speechSeconds: TimeInterval = 0, speechLevelBeforeDecibels: Float? = nil, speechLevelAfterDecibels: Float? = nil,
            learnedGainDecibels: Float = 0, peakAppliedGainDecibels: Float = 0, cappedFraction: Double = 0
        ) {
            self.speechSeconds = speechSeconds
            self.speechLevelBeforeDecibels = speechLevelBeforeDecibels
            self.speechLevelAfterDecibels = speechLevelAfterDecibels
            self.learnedGainDecibels = learnedGainDecibels
            self.peakAppliedGainDecibels = peakAppliedGainDecibels
            self.cappedFraction = cappedFraction
        }

        /// The gain wanted was out of reach for most of the speech: the microphone is quieter than
        /// the most this is allowed to correct.
        public var hitCap: Bool { speechSeconds >= MicrophoneLeveler.minimumSpeechToJudge && cappedFraction >= 0.5 }

        /// The person's voice stayed very quiet in the file even after the most the leveler may do.
        /// Never true for someone who did not speak: it needs speech heard and judged.
        public var voiceIsVeryQuiet: Bool {
            guard hitCap, let after = speechLevelAfterDecibels else { return false }
            return after < MicrophoneLeveler.veryQuietDecibels
        }

        /// What a person is told when `voiceIsVeryQuiet`.
        public var veryQuietSentence: String? {
            voiceIsVeryQuiet
                ? "Your voice was very quiet in this recording even after boosting it. Check Input volume in System Settings > Sound."
                : nil
        }
    }

    /// Less speech than this is not enough to say anything about the person's voice.
    static let minimumSpeechToJudge: TimeInterval = 3
    /// Speech still under this after the largest boost is "very quiet".
    static let veryQuietDecibels: Float = -32

    // State carried across calls.
    private var position = 0
    private var microphoneEnergy = 0.0
    private var systemEnergy = 0.0
    private var outputEnergy = 0.0

    /// The room, as the quietest recent block of the microphone: nil until a block has a signal.
    private var noiseFloor: Double?
    /// What the room sounds like on average between the person's words. A room whose noise comes and
    /// goes has blocks far under what is heard in it, and the floor follows those: the average is what
    /// a boost would raise.
    private var roomPower: Double?
    private var runOfSpeech = 0
    private var hasLevel = false
    private var levelPower = 0.0
    private var learnedDecibels: Float = 0
    private var appliedDecibels: Float = 0
    private var quietBlocks = MicrophoneLeveler.holdBlocks

    /// The gain being applied right now, and the step that takes it to where the block ends.
    private var gain: Float = 1
    private var blockEndGain: Float = 1
    private var gainStep: Float = 0

    private var speechBlocks = 0
    private var cappedBlocks = 0
    private var speechEnergyBefore = 0.0
    private var speechEnergyAfter = 0.0
    private var peakAppliedDecibels: Float = 0

    public init() {}

    /// The gain being applied to the microphone at the end of what was processed, in decibels. Never negative.
    public var appliedGainDecibels: Float { appliedDecibels }

    /// The gain the leveler has learned, which it applies while the Mac is quiet.
    public var learnedGainDecibels: Float { learnedDecibels }

    /// What was heard and done so far.
    public var summary: Summary {
        let samples = Double(speechBlocks * Self.blockFrames * AudioMixer.channelCount)
        return Summary(
            speechSeconds: Double(speechBlocks) * Self.blockSeconds,
            speechLevelBeforeDecibels: speechBlocks > 0 ? Self.decibels(ofPower: speechEnergyBefore / samples) : nil,
            speechLevelAfterDecibels: speechBlocks > 0 ? Self.decibels(ofPower: speechEnergyAfter / samples) : nil,
            learnedGainDecibels: learnedDecibels,
            peakAppliedGainDecibels: peakAppliedDecibels,
            cappedFraction: speechBlocks > 0 ? Double(cappedBlocks) / Double(speechBlocks) : 0
        )
    }

    /// The microphone with its gain applied. `microphone` and `system` are interleaved stereo for the
    /// same stretch of the track, and `system` is only listened to, never changed. A `system` that is
    /// shorter than `microphone` counts as silent for the rest.
    public mutating func process(_ microphone: [Float], system: [Float]) -> [Float] {
        let frames = microphone.count / 2
        // The system lane is read as far as it goes and counts as silent after that.
        let heard = min(system.count / 2, frames)
        var output = [Float](repeating: 0, count: frames * 2)
        microphone.withUnsafeBufferPointer { microphone in
            system.withUnsafeBufferPointer { system in
                output.withUnsafeMutableBufferPointer { output in
                    var frame = 0
                    while frame < frames {
                        // Up to the end of the block or of the input, whichever comes first. The energies
                        // are added to in the order the samples come, so the cut changes nothing.
                        let start = frame
                        let end = min(frame + Self.blockFrames - position, frames)
                        var gain = self.gain
                        var microphoneEnergy = self.microphoneEnergy
                        var systemEnergy = self.systemEnergy
                        var outputEnergy = self.outputEnergy
                        while frame < end {
                            gain += gainStep
                            let left = Self.sound(microphone[frame * 2])
                            let right = Self.sound(microphone[frame * 2 + 1])
                            let leveledLeft = Self.softLimit(left * gain)
                            let leveledRight = Self.softLimit(right * gain)
                            output[frame * 2] = leveledLeft
                            output[frame * 2 + 1] = leveledRight
                            microphoneEnergy += Double(left * left + right * right)
                            outputEnergy += Double(leveledLeft * leveledLeft + leveledRight * leveledRight)
                            if frame < heard {
                                let systemLeft = Self.sound(system[frame * 2])
                                let systemRight = Self.sound(system[frame * 2 + 1])
                                systemEnergy += Double(systemLeft * systemLeft + systemRight * systemRight)
                            }
                            frame += 1
                        }
                        position += end - start
                        self.gain = gain
                        self.microphoneEnergy = microphoneEnergy
                        self.systemEnergy = systemEnergy
                        self.outputEnergy = outputEnergy
                        if position == Self.blockFrames { finishBlock() }
                    }
                }
            }
        }
        return output
    }

    /// A corrupt sample is silence, as in the mix.
    @inline(__always)
    private static func sound(_ sample: Float) -> Float { sample.isFinite ? sample : 0 }

    // MARK: A block

    private mutating func finishBlock() {
        let samples = Double(Self.blockFrames * AudioMixer.channelCount)
        let microphonePower = microphoneEnergy / samples
        let systemPower = systemEnergy / samples

        // Blocks with no signal at all (a microphone that has not started, a hole in its lane) say
        // nothing about the room: the floor would fall to nothing and take minutes to climb back.
        if microphonePower > Self.minimumNoiseFloor {
            if let floor = noiseFloor {
                noiseFloor = microphonePower < floor ? microphonePower : floor * Self.floorRise
            } else {
                noiseFloor = microphonePower
            }
        }
        let floor = noiseFloor ?? Self.minimumNoiseFloor

        quietBlocks = systemPower > Self.activeSystemLimit ? 0 : min(quietBlocks + 1, Self.holdBlocks)
        let macHasBeenQuiet = quietBlocks >= Self.holdBlocks

        let isSpeech = microphonePower > max(floor * 9, Self.minimumSpeech)
        if !isSpeech, microphonePower > Self.minimumNoiseFloor {
            let seconds = microphonePower < (roomPower ?? microphonePower) ? Self.roomFallSeconds : Self.roomRiseSeconds
            let alpha = 1 - exp(-Self.blockSeconds / seconds)
            roomPower = roomPower.map { $0 + alpha * (microphonePower - $0) } ?? microphonePower
        }
        runOfSpeech = isSpeech ? runOfSpeech + 1 : max(runOfSpeech - 3, 0)
        // The same wait that applies the gain: the call's echo outlasts the call by the delay of the
        // speakers and the room, and a microphone that is still hearing it is not hearing a person.
        if macHasBeenQuiet, systemPower < Self.learningSystemLimit, isSpeech, runOfSpeech >= Self.sustainedBlocks {
            learn(from: microphonePower, noisePower: max(floor, roomPower ?? floor))
        }

        let wanted = macHasBeenQuiet ? learnedDecibels : 0
        if wanted < appliedDecibels {
            appliedDecibels = max(appliedDecibels - Self.fallPerBlock, wanted)
        } else {
            appliedDecibels = min(appliedDecibels + Self.risePerBlock, wanted)
        }
        peakAppliedDecibels = max(peakAppliedDecibels, appliedDecibels)

        // The next block ramps from where this one ended to the gain just decided.
        gain = blockEndGain
        blockEndGain = appliedDecibels > 0 ? Float(pow(10, Double(appliedDecibels) / 20)) : 1
        gainStep = (blockEndGain - gain) / Float(Self.blockFrames)

        position = 0
        microphoneEnergy = 0
        systemEnergy = 0
        outputEnergy = 0
    }

    private mutating func learn(from power: Double, noisePower: Double) {
        let alpha = 1 - exp(-Self.blockSeconds / Self.levelSeconds)
        levelPower = hasLevel ? levelPower + alpha * (power - levelPower) : power
        hasLevel = true

        let level = Self.decibels(ofPower: levelPower)
        // How far the room's own noise can be raised before it is heard: none of it when the room is loud.
        let noiseRoom = max(Self.noiseCeilingDecibels - Self.decibels(ofPower: noisePower), 0)
        let allowed = min(Self.maximumGainDecibels, noiseRoom)
        let wanted = max(Self.targetDecibels - level, 0)

        let target = min(wanted, allowed)
        let seconds = target < learnedDecibels ? Self.learnedFallSeconds : Self.learnedRiseSeconds
        learnedDecibels += (target - learnedDecibels) * Float(1 - exp(-Self.blockSeconds / seconds))
        // Below a hundredth of a decibel it is nothing, and it must be exactly nothing to leave the sound untouched.
        if learnedDecibels < 0.005 { learnedDecibels = 0 }

        speechBlocks += 1
        if wanted > allowed { cappedBlocks += 1 }
        speechEnergyBefore += microphoneEnergy
        speechEnergyAfter += outputEnergy
    }

    // MARK: Maths

    /// Untouched up to the knee, bent smoothly above it and never past full scale.
    static func softLimit(_ value: Float) -> Float {
        let magnitude = abs(value)
        guard magnitude > limiterKnee else { return value }
        let headroom = limiterCeiling - limiterKnee
        let limited = limiterKnee + headroom * tanh((magnitude - limiterKnee) / headroom)
        return value < 0 ? -limited : limited
    }

    static func decibelsToPower(_ decibels: Double) -> Double { pow(10, decibels / 10) }

    static func decibels(ofPower power: Double) -> Float { Float(10 * log10(max(power, 1e-12))) }
}
