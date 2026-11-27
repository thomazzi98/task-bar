@preconcurrency import AVFoundation
import Foundation

/// Plays an audio file into a meeting as if it were captured live. Used by the developer commands
/// and nothing else, so the whole pipeline can be checked from files.
///
/// Pull-driven (`AsyncStream(unfolding:)`): a buffer is read only when the consumer asks for the
/// next one, so a slow consumer slows the file down instead of overflowing a queue, which a
/// bounded live stream would answer by dropping audio.
///
/// Host times come from a schedule, not from the moment of delivery. A consumer that is a little
/// late then sees the same contiguous timeline a perfect one would, where real capture would have
/// shown gaps that this source has no business inventing.
final class FileAudioSource: AudioSource, @unchecked Sendable {
    private let url: URL
    private let realtime: Bool
    private let chunkFrames: AVAudioFrameCount
    private let lock = NSLock()
    private var startOffset: TimeInterval
    private let lostRanges: [ClosedRange<TimeInterval>]
    private var file: AVAudioFile?
    private var stopped = false

    /// `realtime` paces delivery at the file's own rate. `startOffset` delays the first buffer, in
    /// audio time, so the file can stand in for a speaker who starts talking later. Buffers that
    /// start inside one of `lostRanges` (seconds into the file) are never delivered, which is what
    /// a device restart looks like to the consumer: a hole in host time.
    init(
        url: URL,
        realtime: Bool,
        startOffset: TimeInterval = 0,
        lostRanges: [ClosedRange<TimeInterval>] = [],
        chunkFrames: AVAudioFrameCount = 4096
    ) {
        self.url = url
        self.realtime = realtime
        self.startOffset = max(startOffset, 0)
        self.lostRanges = lostRanges
        self.chunkFrames = chunkFrames
    }

    func start() throws -> AsyncStream<AudioSourceEvent> {
        lock.lock()
        defer { lock.unlock() }
        // A second start continues where the file stopped, which is what a pause means for a file.
        let file = try self.file ?? AVAudioFile(forReading: url)
        self.file = file
        stopped = false
        let offset = startOffset
        startOffset = 0

        let reader = Reader(
            file: file,
            name: url.lastPathComponent,
            realtime: realtime,
            offset: offset,
            lostRanges: lostRanges,
            chunkFrames: chunkFrames,
            isStopped: { [weak self] in self?.isStopped ?? true }
        )
        return AsyncStream(unfolding: { await reader.next() })
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    /// Hands out the stream's events one at a time. Touched by one consumer, one call at a time.
    private final class Reader: @unchecked Sendable {
        private enum Phase { case announce, reading, finishing, done }

        private let file: AVAudioFile
        private let name: String
        private let realtime: Bool
        private let offset: TimeInterval
        private let lostRanges: [ClosedRange<TimeInterval>]
        private let chunkFrames: AVAudioFrameCount
        private let isStopped: @Sendable () -> Bool
        private let baseTicks = mach_absolute_time()
        private let baseInstant = ContinuousClock.now
        private var phase = Phase.announce
        private var framesRead: AVAudioFramePosition = 0

        init(
            file: AVAudioFile,
            name: String,
            realtime: Bool,
            offset: TimeInterval,
            lostRanges: [ClosedRange<TimeInterval>],
            chunkFrames: AVAudioFrameCount,
            isStopped: @escaping @Sendable () -> Bool
        ) {
            self.file = file
            self.name = name
            self.realtime = realtime
            self.offset = offset
            self.lostRanges = lostRanges
            self.chunkFrames = chunkFrames
            self.isStopped = isStopped
        }

        func next() async -> AudioSourceEvent? {
            switch phase {
            case .announce:
                phase = .reading
                return .status(.running(name))
            case .reading:
                return await readNext()
            case .finishing:
                phase = .done
                return .status(.finished)
            case .done:
                return nil
            }
        }

        private func readNext() async -> AudioSourceEvent? {
            while true {
                guard !isStopped(), file.framePosition < file.length else { return await finish() }
                let format = file.processingFormat
                let rate = format.sampleRate
                let fileTime = Double(file.framePosition) / rate
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else { return await finish() }
                do {
                    try file.read(into: buffer, frameCount: chunkFrames)
                } catch {
                    return await finish()
                }
                guard buffer.frameLength > 0 else { return await finish() }

                let startTime = offset + Double(framesRead) / rate
                framesRead += AVAudioFramePosition(buffer.frameLength)
                if lostRanges.contains(where: { $0.contains(fileTime) }) { continue }

                if realtime {
                    // A live source hands over a buffer once it has been captured, that is, at its end.
                    let due = baseInstant.advanced(by: .seconds(startTime + Double(buffer.frameLength) / rate))
                    do {
                        try await Task.sleep(until: due, clock: .continuous)
                    } catch {
                        return await finish()
                    }
                    if isStopped() { return await finish() }
                }
                let hostTime = baseTicks &+ HostClock.ticks(forSeconds: startTime)
                return .chunk(AudioChunk(buffer: buffer, hostTime: hostTime))
            }
        }

        private func finish() async -> AudioSourceEvent? {
            phase = .finishing
            return await next()
        }
    }
}
