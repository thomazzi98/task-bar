import Foundation

/// What went wrong with one of a meeting's audio sources or its recogniser, in the few ways it
/// really can, so the panel says it in one line a person understands during a call. The system's
/// own text ("AudioHardwareCreateProcessTap failed ('!obj', 560947818)") goes to the log, never to
/// the panel.
///
/// The notice names the source before the line ("Microphone: …", "Mac audio: …"), so a line does
/// not repeat it.
public enum SourceFailure: Equatable, Sendable {
    /// The device was unplugged, switched, or is not ready: it may well work again in a moment.
    case deviceChanged
    /// macOS refused the capture, which for the Mac's audio is almost always the permission.
    case notAllowed
    /// The device delivers audio in a format that cannot be read.
    case unsupportedFormat
    /// There is no device to capture from: no microphone, or no audio output.
    case noDevice
    /// The recogniser has no model for the language on this Mac.
    case speechModelMissing
    /// The model could not be downloaded.
    case speechModelDownload
    /// The recogniser does not support the language at all.
    case languageNotSupported
    /// The recogniser would not start.
    case recognitionWouldNotStart
    /// The recogniser failed mid-meeting. It starts again with the next audio.
    case recognitionStopped
    /// Anything else: said in general terms for the source it happened to.
    case unknown

    /// What a Core Audio status means, for the codes the process tap and the aggregate device
    /// really return. Core Audio statuses are four characters (`'!dev'`) packed into a number.
    public init(coreAudioStatus status: Int32) {
        switch UInt32(bitPattern: status) {
        case Self.code("!dev"), Self.code("!obj"), Self.code("!str"), Self.code("stop"), Self.code("nrdy"):
            self = .deviceChanged
        case Self.code("nope"), Self.code("!hog"), Self.code("unop"):
            self = .notAllowed
        case Self.code("!dat"), Self.code("fmt?"):
            self = .unsupportedFormat
        default:
            self = .unknown
        }
    }

    /// The line for the panel. `speaker` says which source it is about, since "no device" is a
    /// missing microphone for one and a missing output for the other; nil is for a meeting that
    /// could not start at all, where either may be the one that failed.
    public func line(for speaker: MeetingSpeaker?) -> String {
        switch self {
        case .deviceChanged:
            switch speaker {
            case .me: "The input device changed or was unplugged."
            case .them: "The audio output changed or went away. Try again in a moment."
            case nil: "An audio device changed or went away. Try again in a moment."
            }
        case .notAllowed:
            switch speaker {
            case .me: "macOS did not allow it. Check Privacy & Security, Microphone, in System Settings."
            case .them: "macOS did not allow it. Check that TaskBar is allowed under System Audio Recording in System Settings."
            case nil: "macOS did not allow it. Check Privacy & Security in System Settings."
            }
        case .unsupportedFormat:
            "An audio device uses a format TaskBar cannot read."
        case .noDevice:
            switch speaker {
            case .me: "No input device was found. Is a microphone connected?"
            case .them: "There is no audio output to capture."
            case nil: "No audio device was found."
            }
        case .speechModelMissing:
            "The speech model for this language is not installed."
        case .speechModelDownload:
            "The speech model could not be downloaded. Try again."
        case .languageNotSupported:
            "This language is not supported for on-device transcription."
        case .recognitionWouldNotStart:
            "Speech recognition could not start."
        case .recognitionStopped:
            "Speech recognition stopped and starts again with the next words."
        case .unknown:
            speaker == nil ? "Audio capture could not be started." : "It could not be started."
        }
    }

    /// The line for a language switch that did not happen, which leaves the old language in force.
    public var languageSwitchLine: String {
        switch self {
        case .speechModelMissing: "Could not switch language: the speech model for it is not installed."
        case .speechModelDownload: "Could not switch language: its speech model could not be downloaded."
        case .languageNotSupported: "Could not switch language: it is not supported for on-device transcription."
        default: "Could not switch language."
        }
    }

    /// A four-character code as the number Core Audio returns.
    private static func code(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
