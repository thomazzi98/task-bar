@preconcurrency import AVFoundation
import Foundation
import TaskBarCore

/// Captures the Mac's audio output for a few seconds while another process plays a sound, and
/// measures what came through. `SoundCheckJudge` in the core decides what that means.
///
/// There is no way to ask macOS whether TaskBar may capture system audio, and a capture that is
/// not allowed delivers silence without any error, so trying is the only test. The same function
/// runs behind the `Sound check` button and `--system-audio-check`.
@available(macOS 14.2, *)
enum SoundCheck {
    /// How long capture listens once audio is really flowing.
    static let window: TimeInterval = 3
    /// How long to wait for audio to start flowing at all. The first start of a capture waits for
    /// the person to answer macOS's permission prompt, and they may take a while.
    static let startTimeout: TimeInterval = 60

    /// What a run measured, and what the capture itself reported, for the developer command.
    struct Report: Sendable {
        var measurement: SoundCheckMeasurement
        var info: SystemAudioSource.Info
        var buffers: Int
        var frames: Int
        /// Every status the source reported, in order.
        var statuses: [String]
        var failures: [String]

        var verdict: SoundCheckVerdict { SoundCheckJudge.verdict(for: measurement) }
    }

    /// What the listener counted.
    private struct Tally: Sendable {
        var peak: Float = 0
        var buffers = 0
        var frames = 0
        var statuses: [String] = []
        var failures: [String] = []
    }

    /// Runs the check.
    ///
    /// The prompt can hold the start up in two ways: the call that starts capture may not return,
    /// or it may return while the first audio only arrives once the prompt is answered. Either
    /// way the test window is counted from the first audio callback, so a capture that was merely
    /// waiting for permission is never taken for one that was refused.
    ///
    /// - Parameter onListening: Called once audio is flowing, after any permission prompt.
    static func run(
        variant: SystemAudioVariant = .a,
        window: TimeInterval = SoundCheck.window,
        startTimeout: TimeInterval = SoundCheck.startTimeout,
        onListening: @escaping @MainActor @Sendable () -> Void = {}
    ) async -> Report {
        let source = SystemAudioSource(variant: variant)
        let stream: AsyncStream<AudioSourceEvent>
        do {
            stream = try await start(source)
        } catch {
            // The person reads a line of ours; the developer command's listing below keeps the system's text.
            Log.meeting.error("the sound check could not start: \(Log.describe(error), privacy: .public)")
            return Report(
                measurement: SoundCheckMeasurement(
                    startFailure: SourceFailure(error).line(for: .them), callbackCount: 0, peak: 0, listenedSeconds: 0
                ),
                info: source.info, buffers: 0, frames: 0, statuses: [], failures: [error.localizedDescription]
            )
        }
        let startedWaiting = ContinuousClock.now

        // A tap is called back only while something plays (see `SystemAudioWatch`). On a quiet
        // Mac none would ever arrive, and the check would wait out its timeout and call a working
        // capture silent. A helper playing at zero volume keeps the output running, unheard.
        let keepAlive = Task.detached { await playSilenceUntilCancelled() }
        defer { keepAlive.cancel() }

        let listener = Task.detached { () -> Tally in
            var tally = Tally()
            for await event in stream {
                switch event {
                case .chunk(let chunk):
                    tally.buffers += 1
                    tally.frames += Int(chunk.buffer.frameLength)
                    tally.peak = max(tally.peak, AudioBuffers.peak(of: chunk.buffer))
                case .status(let status):
                    tally.statuses.append("\(status)")
                    if case .failed(let reason) = status { tally.failures.append(reason) }
                }
            }
            return tally
        }

        // Audio has to be flowing before the window starts.
        let deadline = startedWaiting.advanced(by: .seconds(startTimeout))
        while source.info.callbackCount == 0, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard source.info.callbackCount > 0 else {
            source.stop()
            let tally = await listener.value
            return Report(
                measurement: SoundCheckMeasurement(
                    callbackCount: 0, peak: tally.peak, listenedSeconds: seconds(ContinuousClock.now - startedWaiting)
                ),
                info: source.info, buffers: tally.buffers, frames: tally.frames, statuses: tally.statuses, failures: tally.failures
            )
        }

        await onListening()
        let began = ContinuousClock.now

        // Another process, because the tap leaves this one out: a sound played here is never heard.
        let player = Task.detached {
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            playSound()
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            playSound()
        }
        try? await Task.sleep(for: .seconds(window))
        player.cancel()
        source.stop()
        let tally = await listener.value

        let info = source.info
        return Report(
            measurement: SoundCheckMeasurement(
                callbackCount: info.callbackCount, peak: tally.peak, listenedSeconds: seconds(ContinuousClock.now - began)
            ),
            info: info, buffers: tally.buffers, frames: tally.frames, statuses: tally.statuses, failures: tally.failures
        )
    }

    private static let soundPath = "/System/Library/Sounds/Glass.aiff"

    /// Fire and forget: `afplay` runs as its own process and ends when the sound does.
    nonisolated static func playSound() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        process.arguments = [soundPath]
        try? process.run()
    }

    /// Plays the same sound at zero volume, over and over, until the task is cancelled. It has to
    /// be another process for the same reason as the audible one.
    private nonisolated static func playSilenceUntilCancelled() async {
        while !Task.isCancelled {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            process.arguments = ["-v", "0", soundPath]
            guard (try? process.run()) != nil else { return }
            // Shorter than the sound (1.65 s), so the output never stops between two of them.
            try? await Task.sleep(for: .seconds(1.2))
            if Task.isCancelled { process.terminate() }
        }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Starts capture on a dispatch thread. `start()` can block while the permission prompt is
    /// up, which must not hold a thread of the concurrency pool, let alone the main one.
    private static func start(_ source: SystemAudioSource) async throws -> AsyncStream<AudioSourceEvent> {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try source.start() })
            }
        }
    }
}
