@preconcurrency import AVFoundation
import Foundation
import Speech
import TaskBarCore

/// `--transcribe-confidence`: transcribes an audio file in the language given, with the recogniser's
/// own confidence in each stretch of text, and prints what it says. Run on the same file with the
/// right and the wrong language, it shows whether confidence tells a wrong language apart (it was
/// measured; see the README). Nothing in the app reads it from here.
enum LanguageConfidenceReport {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run(file: URL, locale: Locale) async throws {
        guard #available(macOS 26.0, *) else { throw Failure("This needs macOS 26 or later.") }
        try await measure(file: file, locale: locale)
    }

    @available(macOS 26.0, *)
    private static func measure(file url: URL, locale: Locale) async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw Failure("\(locale.identifier) is not supported by the speech engine on this Mac.")
        }
        // The meeting's own options, plus the confidence of each stretch of text.
        let transcriber = SpeechTranscriber(
            locale: supported,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Failure("The speech model is not ready.")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let converter = AudioBufferConverter(outputFormat: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()

        let collector = Task { () -> (texts: [String], confidences: [(value: Double, characters: Int)]) in
            var texts: [String] = []
            var confidences: [(Double, Int)] = []
            do {
                for try await result in transcriber.results where result.isFinal {
                    texts.append(String(result.text.characters))
                    for run in result.text.runs {
                        guard let confidence = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
                        confidences.append((confidence, result.text[run.range].characters.count))
                    }
                }
            } catch {
                FileHandle.standardError.write(Data("results failed: \(error.localizedDescription)\n".utf8))
            }
            return (texts, confidences)
        }

        let file = try AVAudioFile(forReading: url)
        try await analyzer.start(inputSequence: stream)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { break }
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            if let converted = converter.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
        }
        continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()

        let collected = await collector.value
        let values = collected.confidences.map(\.value)
        let totalCharacters = collected.confidences.reduce(0) { $0 + $1.characters }
        let weighted = totalCharacters > 0
            ? collected.confidences.reduce(0.0) { $0 + $1.value * Double($1.characters) } / Double(totalCharacters)
            : 0
        let mean = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        print("file: \(url.lastPathComponent)")
        print("language: \(supported.identifier(.bcp47))")
        print("final results: \(collected.texts.count), stretches with a confidence: \(values.count)")
        print(String(format: "mean confidence: %.3f (weighted by characters: %.3f, lowest %.3f)", mean, weighted, values.min() ?? 0))
        print("text: \(collected.texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))")
    }
}
