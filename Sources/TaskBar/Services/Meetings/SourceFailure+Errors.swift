import Foundation
import TaskBarCore

extension SourceFailure {
    /// What an error thrown while a source starts or runs means for the person. `fallback` is for
    /// an error that is none of the known ones, and is what that source gets said in general terms.
    init(_ error: any Error, otherwise fallback: SourceFailure = .unknown) {
        switch error {
        case let capture as AudioCaptureError: self = capture.failure
        case let dictation as DictationError: self = dictation.failure ?? fallback
        default: self = fallback
        }
    }
}

extension AudioCaptureError {
    var failure: SourceFailure {
        switch self {
        case .coreAudio(_, let status): SourceFailure(coreAudioStatus: status)
        case .noDevice: .noDevice
        case .invalidFormat: .unsupportedFormat
        case .alreadyRunning, .engine: .unknown
        }
    }

    /// For the log: which call failed and with which status, which is what finds it in the headers.
    /// Nothing the person typed is in it.
    var logDescription: String {
        switch self {
        case .coreAudio(let call, let status): "\(call) failed (\(Self.describe(status)))"
        case .alreadyRunning: "already running"
        case .invalidFormat(let detail), .engine(let detail), .noDevice(let detail): detail
        }
    }
}

extension DictationError {
    /// What the failure means for a meeting's source, when it is one of the ways a source fails.
    var failure: SourceFailure? {
        switch self {
        case .unsupportedLanguage: .languageNotSupported
        case .speechModelUnavailable: .speechModelMissing
        case .speechModelDownloadFailed: .speechModelDownload
        case .noMicrophone: .noDevice
        case .microphoneDenied: .notAllowed
        case .needsBundledApp, .speechRecognitionDenied, .engineFailure: nil
        }
    }
}
