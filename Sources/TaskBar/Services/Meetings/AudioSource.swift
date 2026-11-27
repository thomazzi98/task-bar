@preconcurrency import AVFoundation
import Foundation
import TaskBarCore

/// A chunk of captured audio and when its first frame was captured (host clock ticks).
///
/// Contract: the producer never touches `buffer` after yielding it, which is what makes the
/// `@unchecked Sendable` honest.
struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    let hostTime: UInt64
}

enum AudioSourceStatus: Sendable, Equatable {
    /// Capturing. Carries the device or file name.
    case running(String)
    /// The device changed or the engine was reconfigured; capture resumes by itself.
    case restarting(String)
    case failed(String)
    case finished
}

enum AudioSourceEvent: Sendable {
    case chunk(AudioChunk)
    case status(AudioSourceStatus)
}

/// Something that produces audio for a meeting: a file, the microphone, or the Mac's output.
protocol AudioSource: AnyObject, Sendable {
    /// Starts capturing. The stream survives device changes: the source restarts itself and
    /// reports it as a status event, so consumers only ever see a jump in host time. May be
    /// called again after `stop()`.
    func start() throws -> AsyncStream<AudioSourceEvent>

    /// Synchronous, idempotent and callable from any thread. Ends the stream with `.finished`.
    func stop()
}

enum AudioCaptureError: LocalizedError, Equatable {
    case alreadyRunning
    case invalidFormat(String)
    case coreAudio(call: String, status: OSStatus)
    case engine(String)
    case noDevice(String)

    var errorDescription: String? {
        switch self {
        case .alreadyRunning:
            "The audio source is already running."
        case .invalidFormat(let detail):
            detail
        case .coreAudio(let call, let status):
            "\(call) failed (\(Self.describe(status)))."
        case .engine(let detail):
            detail
        case .noDevice(let detail):
            detail
        }
    }

    /// Core Audio statuses are mostly four-character codes ('!dev', 'nope'); the number alone
    /// is not searchable.
    static func describe(_ status: OSStatus) -> String {
        let code = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            return "'\(String(decoding: bytes, as: UTF8.self))', \(status)"
        }
        return "\(status)"
    }
}

/// The producing end of a source's stream.
///
/// Bounded on purpose: if the consumer stalls, the oldest audio is dropped instead of memory
/// growing for as long as the stall lasts. The drops are counted, and reported as a status once the
/// consumer has caught up (a status queued while it is stalled would just be pushed out by the
/// next chunk). The transcriber's timeline already treats the hole as a gap and fills it.
final class AudioEventPipe: @unchecked Sendable {
    let stream: AsyncStream<AudioSourceEvent>
    private let continuation: AsyncStream<AudioSourceEvent>.Continuation
    private let lock = NSLock()
    private var name: String
    private var droppedChunks = 0
    private var reportIsPending = false

    /// `capacity` is a number of chunks: pick it for about ten seconds of the source's own buffer size.
    init(capacity: Int, name: String) {
        (stream, continuation) = AsyncStream.makeStream(of: AudioSourceEvent.self, bufferingPolicy: .bufferingNewest(capacity))
        self.name = name
    }

    var droppedChunkCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return droppedChunks
    }

    func setName(_ name: String) {
        lock.lock()
        self.name = name
        lock.unlock()
    }

    func yield(_ chunk: AudioChunk) {
        switch continuation.yield(.chunk(chunk)) {
        case .dropped:
            lock.lock()
            droppedChunks += 1
            reportIsPending = true
            lock.unlock()
        case .enqueued(let remaining) where remaining > 0:
            // Room is left, so the consumer is keeping up again.
            lock.lock()
            let report = reportIsPending
            reportIsPending = false
            let total = droppedChunks
            let name = name
            lock.unlock()
            if report {
                continuation.yield(.status(.running("\(name) (fell behind, \(total) buffers dropped so far)")))
            }
        default:
            break
        }
    }

    func yield(_ status: AudioSourceStatus) {
        continuation.yield(.status(status))
    }

    func finish() {
        continuation.finish()
    }
}

/// Small operations on PCM buffers, shared by the sources and the transcriber.
enum AudioBuffers {
    /// A copy that the producer can keep reusing the original of. Works for any format whose
    /// buffers `AVAudioPCMBuffer` can hold (float or integer, interleaved or not).
    static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = buffer.frameLength
        guard frames > 0, let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: frames) else { return nil }
        copy.frameLength = frames
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard source.count == destination.count else { return nil }
        for index in 0..<source.count {
            guard let from = source[index].mData, let to = destination[index].mData else { return nil }
            memcpy(to, from, Int(min(source[index].mDataByteSize, destination[index].mDataByteSize)))
        }
        return copy
    }

    /// Copies the tap's audio out of an IO block's buffer list, which is only valid during the call.
    /// The aggregate device can carry other streams too (variant B includes the output device's own
    /// inputs), so the buffers with the tap's channel count are picked, and the last ones, because
    /// the tap's stream comes last. Nil when there is nothing usable.
    static func copyTapInput(_ list: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let channels = format.channelCount
        guard bytesPerFrame > 0, channels > 0 else { return nil }

        // One buffer holds every channel of an interleaved format; a planar one has one each.
        let wanted = format.isInterleaved ? 1 : Int(channels)
        let channelsPerBuffer: UInt32 = format.isInterleaved ? channels : 1
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let candidates = source.filter { $0.mNumberChannels == channelsPerBuffer && $0.mData != nil && $0.mDataByteSize > 0 }
        guard candidates.count >= wanted else { return nil }
        let picked = candidates.suffix(wanted)

        let frames = (picked.first.map { Int($0.mDataByteSize) } ?? 0) / bytesPerFrame
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        let destination = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard destination.count == wanted else { return nil }
        for (index, audio) in picked.enumerated() {
            guard let from = audio.mData, let to = destination[index].mData else { return nil }
            memcpy(to, from, min(frames * bytesPerFrame, Int(destination[index].mDataByteSize)))
        }
        return buffer
    }

    /// A buffer of zeros: the stand-in for audio that was lost or muted.
    static func silence(format: AVAudioFormat, frames: Int) -> AVAudioPCMBuffer? {
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        // Allocation does not promise zeroed memory.
        for audio in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = audio.mData { memset(data, 0, Int(audio.mDataByteSize)) }
        }
        return buffer
    }

    /// Largest absolute sample, 0...1. Zero for formats this does not read.
    static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        let channels = Int(buffer.format.channelCount)
        // An interleaved buffer is one plane of all the channels' samples.
        let planes = buffer.format.isInterleaved ? 1 : channels
        let samples = buffer.format.isInterleaved ? frames * channels : frames

        var peak: Float = 0
        if let data = buffer.floatChannelData {
            for plane in 0..<planes {
                peak = max(peak, AudioLevel.peak(UnsafeBufferPointer(start: data[plane], count: samples)))
            }
        } else if let data = buffer.int16ChannelData {
            for plane in 0..<planes {
                peak = max(peak, AudioLevel.peak(UnsafeBufferPointer(start: data[plane], count: samples)))
            }
        }
        return peak
    }

    static func seconds(of buffer: AVAudioPCMBuffer) -> TimeInterval {
        buffer.format.sampleRate > 0 ? Double(buffer.frameLength) / buffer.format.sampleRate : 0
    }

    /// `48000 Hz, 1 ch, Float32` for logs and the check commands.
    static func describe(_ format: AVAudioFormat) -> String {
        let kind: String
        switch format.commonFormat {
        case .pcmFormatFloat32: kind = "Float32"
        case .pcmFormatFloat64: kind = "Float64"
        case .pcmFormatInt16: kind = "Int16"
        case .pcmFormatInt32: kind = "Int32"
        default: kind = "other"
        }
        let layout = format.channelCount > 1 ? (format.isInterleaved ? ", interleaved" : ", non-interleaved") : ""
        return "\(Int(format.sampleRate.rounded())) Hz, \(format.channelCount) ch, \(kind)\(layout)"
    }
}

/// Host clock arithmetic for sources that synthesise their own timestamps.
enum HostClock {
    private static let timebase: mach_timebase_info_data_t = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return timebase
    }()

    /// Ticks in `seconds`.
    static func ticks(forSeconds seconds: TimeInterval) -> UInt64 {
        let nanoseconds = max(seconds, 0) * 1_000_000_000
        return UInt64(nanoseconds * Double(timebase.denom) / Double(max(timebase.numer, 1)))
    }
}
