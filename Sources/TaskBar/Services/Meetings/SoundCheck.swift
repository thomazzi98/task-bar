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
            return Report(
                measurement: SoundCheckMeasurement(startFailure: error.localizedDescription, callbackCount: 0, peak: 0, listenedSeconds: 0),
                info: source.info, buffers: 0, frames: 0, statuses: [], failures: [error.localizedDescription]
            )
        }
        let startedWaiting = ContinuousClock.now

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

    /// Fire and forget: `afplay` runs as its own process and ends when the sound does.
    nonisolated static func playSound() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        process.arguments = ["/System/Library/Sounds/Glass.aiff"]
        try? process.run()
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
