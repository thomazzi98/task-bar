@preconcurrency import AVFoundation
import Foundation
import TaskBarCore

/// What `--screen-record` prints about the microphone and the sound devices around a recording:
/// the facts that settle the open questions about a quiet voice. Never a device's name, which is
/// the person's.
enum MicrophoneReport {
    /// What the system said while the recording ran.
    struct Devices {
        var inputTransport: String
        var inputSampleRate: Double?
        var microphoneMode: String
        var outputIsBuiltInSpeaker: Bool

        /// Read while the recording is running: the microphone mode only means something then.
        static func read() -> Devices {
            let input = AudioDevices.describeDefault(input: true)
            return Devices(
                inputTransport: input?.transport ?? "none",
                inputSampleRate: input?.sampleRate,
                microphoneMode: describe(AVCaptureDevice.activeMicrophoneMode),
                outputIsBuiltInSpeaker: AudioDevices.defaultOutputIsBuiltInSpeaker()
            )
        }

        private static func describe(_ mode: AVCaptureDevice.MicrophoneMode) -> String {
            switch mode {
            case .standard: "standard"
            case .wideSpectrum: "wide spectrum"
            case .voiceIsolation: "voice isolation"
            @unknown default: "unknown"
            }
        }
    }

    static func show(statistics: ScreenRecordingStatistics, requested: Bool, levelerEnabled: Bool, devices: Devices) {
        guard requested else {
            print("microphone detail: off")
            return
        }
        let rate = statistics.microphoneSampleRate > 0 ? "\(Int(statistics.microphoneSampleRate)) Hz" : "none received"
        print("microphone detail: buffers at \(rate); format changed \(statistics.microphoneFormatChanges) time(s); gaps (nothing for more than \(Int(MicrophoneGapWatch.tolerance)) s) total \(String(format: "%.2f", statistics.microphoneGapSeconds)) s\(MicrophoneGapWatch.sentence(forGapSeconds: statistics.microphoneGapSeconds) == nil ? "" : " (told to the person)")")
        let deviceRate = devices.inputSampleRate.map { "\(Int($0)) Hz" } ?? "unknown rate"
        print("                   default input: \(devices.inputTransport), \(deviceRate); activeMicrophoneMode \(devices.microphoneMode); default output is the built-in speaker: \(devices.outputIsBuiltInSpeaker ? "yes" : "no")")

        guard levelerEnabled else {
            print("microphone level:  leveler OFF (--tune-no-leveler): the microphone went into the mix as captured")
            return
        }
        guard let leveler = statistics.microphoneLeveler else {
            print("microphone level:  no leveler ran (no microphone audio in this recording)")
            return
        }
        guard let before = leveler.speechLevelBeforeDecibels, let after = leveler.speechLevelAfterDecibels else {
            print("microphone level:  leveler ON; it heard no speech while the Mac was quiet, so it learned nothing and applied a gain of \(String(format: "%.1f", leveler.peakAppliedGainDecibels)) dB")
            return
        }
        print("microphone level:  leveler ON; speech while the Mac was quiet: \(String(format: "%.1f", leveler.speechSeconds)) s, RMS of its active blocks \(String(format: "%.1f", before)) dBFS before and \(String(format: "%.1f", after)) dBFS after the gain")
        print("                   gain settled at \(String(format: "%.1f", leveler.learnedGainDecibels)) dB, largest applied \(String(format: "%.1f", leveler.peakAppliedGainDecibels)) dB (never above \(Int(MicrophoneLeveler.maximumGainDecibels)) dB, target \(Int(MicrophoneLeveler.targetDecibels)) dBFS); the gain wanted was out of reach in \(String(format: "%.0f", leveler.cappedFraction * 100))% of the speech: cap \(leveler.hitCap ? "HIT" : "not hit"); voice very quiet: \(leveler.voiceIsVeryQuiet ? "yes, told to the person" : "no")")
    }
}
