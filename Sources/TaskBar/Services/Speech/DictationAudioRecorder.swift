@preconcurrency import AVFoundation
import Foundation
import TaskBarCore

/// What a dictation heard, kept in memory as 16 kHz mono samples until it has stopped, so that
/// Whisper can be sent it. Only exists while the setting is on; nothing is written anywhere.
///
/// `append` runs on the audio thread, so everything is behind a lock. Beyond ten minutes it stops
/// keeping anything and the dictation is left as Apple wrote it: a part of the audio is never sent
/// as if it were the whole.
final class DictationAudioRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private let converter = PCM16.makeConverter()
    private var samples: [Int16] = []
    private var isFull = false
    private let limit = Int(DictationRefinement.maximumSeconds) * PCM16.sampleRate

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !isFull, let converted = converter?.convert(buffer) else { return }
        let chunk = PCM16.samples(of: converted)
        if samples.count + chunk.count > limit {
            isFull = true
            samples = []
        } else {
            samples += chunk
        }
    }

    /// Everything kept, once. Empty when the dictation was longer than the limit.
    func take() -> [Int16] {
        lock.lock()
        defer { lock.unlock() }
        defer { samples = [] }
        return isFull ? [] : samples
    }
}
