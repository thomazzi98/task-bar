import Foundation

/// What a sound check measured: the Mac's audio output captured for a few seconds while a sound
/// played from another process.
public struct SoundCheckMeasurement: Equatable, Sendable {
    /// Why capture could not start at all, in words. Nil when it started.
    public var startFailure: String?
    /// Times the audio device called back, whether or not it carried audio.
    public var callbackCount: Int
    /// The loudest sample heard, 0...1.
    public var peak: Float
    /// How long capture was running, counted from the moment it actually started. The first start
    /// waits for the user to answer the system's permission prompt, and that wait is not listening.
    public var listenedSeconds: TimeInterval

    public init(startFailure: String? = nil, callbackCount: Int, peak: Float, listenedSeconds: TimeInterval) {
        self.startFailure = startFailure
        self.callbackCount = callbackCount
        self.peak = peak
        self.listenedSeconds = listenedSeconds
    }
}

/// What the sound check concludes.
public enum SoundCheckVerdict: Equatable, Sendable {
    /// The sound came through: the Mac's audio can be captured.
    case heard
    /// Capture ran for the whole test and heard nothing. macOS delivers silence, with no error,
    /// to an app that is not allowed to capture system audio, so this is what a missing
    /// permission looks like. The volume and the mute key play no part: the capture is taken
    /// before them (the same peak was measured with the output muted and at zero volume).
    /// `deviceCalledBack` is false when not even an empty buffer arrived.
    case silent(deviceCalledBack: Bool)
    /// Capture did not run long enough to tell.
    case inconclusive
    /// Capture could not be set up.
    case couldNotStart(String)

    public var isHeard: Bool { self == .heard }

    /// The line shown as the result.
    public var title: String {
        switch self {
        case .heard:
            "Heard this Mac's audio"
        case .silent:
            "TaskBar cannot hear this Mac's audio. macOS may have blocked it without telling you."
        case .inconclusive:
            "The sound check did not run long enough to tell."
        case .couldNotStart:
            "The sound check could not start."
        }
    }

    /// What to try, shown under the result when there is something to try.
    public var advice: String? {
        switch self {
        case .heard:
            nil
        case .silent(let deviceCalledBack):
            deviceCalledBack
                ? "Allow TaskBar under System Audio Recording in System Settings, then try again."
                : "No audio arrived from the Mac's output. Check the output device, and that TaskBar is allowed under System Audio Recording."
        case .inconclusive:
            "Try it again."
        case .couldNotStart(let reason):
            reason
        }
    }

    /// Whether switching the permission on is a sensible next step.
    public var suggestsPrivacySettings: Bool {
        if case .silent = self { return true }
        return false
    }
}

public enum SoundCheckJudge {
    /// How long capture must have been running before silence counts as a result.
    public static let minimumListeningSeconds: TimeInterval = 2.5

    /// A reading is audible above the same threshold the meters use for a dead source.
    public static func isAudible(peak: Float) -> Bool {
        AudioLevel.decibels(fromLinear: peak) > LevelMeter.silenceThresholdDecibels
    }

    /// Judges a measurement. Sound that was heard settles it whatever the time; silence only does
    /// once capture has really been running for the test window, so a start that was held up by
    /// a permission prompt is never mistaken for a block.
    public static func verdict(for measurement: SoundCheckMeasurement) -> SoundCheckVerdict {
        if let failure = measurement.startFailure { return .couldNotStart(failure) }
        if isAudible(peak: measurement.peak) { return .heard }
        guard measurement.listenedSeconds >= minimumListeningSeconds else { return .inconclusive }
        return .silent(deviceCalledBack: measurement.callbackCount > 0)
    }

    /// During a meeting: whether to offer the sound check. The microphone has produced speech, the
    /// Mac's audio has been delivered and silent for the minute that makes the panel say so
    /// (`OtherSideStatus`, which counts audio that arrived and not the clock, so a quiet Mac is
    /// never offered a check for being quiet), and nobody is speaking right now, so the sound the
    /// check plays lands in a pause and not over a sentence.
    public static func offersCheckDuringMeeting(
        otherSide: OtherSideStatus,
        microphoneHasSpoken: Bool,
        someoneIsSpeaking: Bool
    ) -> Bool {
        otherSide == .silent && microphoneHasSpoken && !someoneIsSpeaking
    }
}
