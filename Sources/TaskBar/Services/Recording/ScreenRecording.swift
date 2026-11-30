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
    /// Told once, on the main actor, when the recording ended by itself (never for a start that
    /// failed, and never for one that `stop()` ended).
    var onEnded: (@MainActor @Sendable (ScreenRecordingResult) -> Void)? { get set }
    /// Told once, on the main actor, when a recording that ended by itself begins to finish its file:
    /// before `onEnded`, which has to wait for the file. Never for one that `stop()` ended.
    var onEnding: (@MainActor @Sendable () -> Void)? { get set }
    /// When capture began. Nil before `start()` has returned.
    var startedAt: Date? { get }
    /// How far making the file has got (0 to 1) while `stop()` is at it, and nil otherwise.
    var finishingProgress: Double? { get }
    /// Stops writing, and returns when nothing more is. Safe in any phase and when repeated.
    func pause() async
    /// Goes on writing, and returns when it does.
    func resume() async
    /// True the moment `pause()` is called and false the moment `resume()` is.
    var isPaused: Bool { get }
    /// What has been recorded so far, with the pauses taken out: the length of the file so far. It
    /// stands still while paused and is the final length once the recording ended.
    var recordedSeconds: TimeInterval { get }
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

    /// The time-stamped name a recording of `name` asks for in `folder`. It looks at no disk: this
    /// runs on the main actor, and the folder may be slow or on the network. The recorder, which
    /// starts off the main thread, takes a free name from this one (`2026-11-28 1430 Safari 2.mp4`
    /// when the first is taken) and never replaces a file.
    static func destination(in folder: URL, startedAt: Date, name: String) -> URL {
        let base = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: name)
        return folder.appendingPathComponent(ScreenRecordingFileNames.finalName(base: base) { _ in false })
    }

    /// Finishes the partial recordings a crash left in `folder`, and says what came of each kind:
    /// what was finished, what was left alone on purpose, and what is the person's and could not be.
    static func recoverUnfinished(in folder: URL) async -> RecoveryReport {
        guard #available(macOS 15.0, *) else { return RecoveryReport() }
        return await ScreenRecorder.recoverUnfinished(in: folder)
    }
}
