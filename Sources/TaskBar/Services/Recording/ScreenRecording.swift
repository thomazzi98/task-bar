import Foundation
import TaskBarCore

/// What the view model needs of a screen recorder, which is all the app uses of `ScreenRecorder`.
///
/// `ScreenRecorder` needs macOS 15 and the view model does not: it is created on every Mac and
/// finds no recorder to make on an older one. The protocol is also where a developer command can
/// put a recorder of its own.
protocol ScreenRecording: AnyObject, Sendable {
    func start() async throws(ScreenRecordingFailure)
    /// Returns when the file is final. Safe to call again: it returns the same result.
    func stop() async -> ScreenRecordingResult
    /// Told once, on the main actor, when the recording ended by itself.
    var onEnded: (@MainActor @Sendable (ScreenRecordingResult) -> Void)? { get set }
    /// When capture began. Nil before `start()` has returned.
    var startedAt: Date? { get }
}

@available(macOS 15.0, *)
extension ScreenRecorder: ScreenRecording {}

/// Makes the recorder for a recording: the real one where there is one.
typealias ScreenRecorderFactory = @MainActor (
    _ target: CaptureTarget, _ options: ScreenRecordingOptions, _ destination: URL
) -> (any ScreenRecording)?

enum ScreenRecorders {
    /// Whether this Mac can record the screen: ScreenCaptureKit's microphone capture needs macOS 15.
    static var isSupported: Bool {
        if #available(macOS 15.0, *) { true } else { false }
    }

    static let live: ScreenRecorderFactory = { target, options, destination in
        guard #available(macOS 15.0, *) else { return nil }
        return ScreenRecorder(target: target, options: options, destination: destination)
    }

    /// The time-stamped name a recording of `name` will have in `folder`.
    static func destination(in folder: URL, startedAt: Date, name: String) -> URL {
        let base = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: name)
        return folder.appendingPathComponent(ScreenRecordingFileNames.finalName(base: base) { candidate in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path)
        })
    }

    /// Finishes the partial recordings a crash left in `folder`.
    static func recoverUnfinished(in folder: URL) async -> Int {
        guard #available(macOS 15.0, *) else { return 0 }
        return await ScreenRecorder.recoverUnfinished(in: folder).recovered.count
    }
}
