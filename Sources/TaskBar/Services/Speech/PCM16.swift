@preconcurrency import AVFoundation
import Foundation

/// 16 kHz mono 16-bit samples, which is what Whisper is sent, taken from captured audio.
enum PCM16 {
    static let sampleRate = 16_000

    static var format: AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(sampleRate), channels: 1, interleaved: true)
    }

    /// A converter from whatever the source delivers to this format, for one source. Not shared:
    /// it remembers the format it last saw.
    static func makeConverter() -> AudioBufferConverter? {
        format.map { AudioBufferConverter(outputFormat: $0) }
    }

    /// The samples of a buffer in this format, as `convert` returns them.
    static func samples(of buffer: AVAudioPCMBuffer) -> [Int16] {
        guard buffer.format.commonFormat == .pcmFormatInt16, let data = buffer.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    }

    /// The whole of an audio file, converted. For the developer commands.
    static func samples(ofFileAt url: URL) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url)
        guard let converter = makeConverter() else { return [] }
        var result: [Int16] = []
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { break }
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            if let converted = converter.convert(buffer) { result += samples(of: converted) }
        }
        return result
    }
}
