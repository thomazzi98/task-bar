@preconcurrency import AVFoundation
import Foundation
import TaskBarCore

/// The dictation commands of `DeveloperCommand`, parsed here so the shared command file only has
/// to route them.
enum DictationCommand: Sendable {
    case overlap(DictationOverlapOptions)
    /// The text fields' dictation, driven with real events and a scripted recogniser.
    case fields
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI.
    case usageError(String)

    static let flags = ["--dictation-overlap", "--dictation-fields"]

    /// A problem with a flag's value, reported as the command's usage error.
    private struct UsageProblem: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static func parse(_ name: String, options: [String]) -> DictationCommand {
        if name == "--dictation-fields" { return .fields }
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1),
                  !options[index + 1].hasPrefix("--")
            else { return nil }
            return options[index + 1]
        }
        func number(_ flag: String, default fallback: Double, in range: ClosedRange<Double>) -> Result<Double, UsageProblem> {
            guard options.contains(flag) else { return .success(fallback) }
            guard let text = value(flag), let parsed = Double(text), range.contains(parsed) else {
                return .failure(UsageProblem("\(flag) takes a number from \(range.lowerBound) to \(range.upperBound)."))
            }
            return .success(parsed)
        }
        do {
            let seconds = try number("--seconds", default: 14, in: 8...120).get()
            return .overlap(DictationOverlapOptions(
                seconds: seconds,
                dictates: !options.contains("--no-dictation"),
                voice: value("--voice").map { URL(fileURLWithPath: $0) },
                voiceVolume: try number("--voice-volume", default: 0.25, in: 0...1).get(),
                locale: value("--locale").map(Locale.init(identifier:)) ?? .current
            ))
        } catch {
            return .usageError(error.message)
        }
    }
}

/// What `--dictation-overlap` was given.
struct DictationOverlapOptions: Sendable {
    var seconds: TimeInterval
    /// Without it the meeting's microphone runs alone, which is the baseline to compare with.
    var dictates: Bool
    /// A sound to play, quietly, from another process while dictation listens.
    var voice: URL?
    var voiceVolume: Double
    var locale: Locale
}

/// The output of the dictation commands.
@MainActor
enum DictationReports {
    static func run(_ command: DictationCommand) async throws {
        switch command {
        case .overlap(let options): try await overlap(options)
        case .fields: try await DictationFieldsCheck.run()
        case .usageError(let message): throw DeveloperUsageError(message: message)
        }
    }

    /// Runs the meeting's microphone source, then a dictation engine beside it, and reports what the
    /// source saw. A field's dictation while a meeting records opens a second `AVAudioEngine` on the
    /// same input, and the answer to "does that disturb the meeting?" is in the numbers: the audio
    /// the source delivered against the clock, the gaps between its buffers, and whether it was
    /// made to restart. Run it with and without `--no-dictation` and compare.
    static func overlap(_ options: DictationOverlapOptions) async throws {
        guard AppBundle.isBundled else {
            throw DictationError.needsBundledApp
        }
        guard await DictationPermissions.requestMicrophone() else { throw DictationError.microphoneDenied }
        if #unavailable(macOS 26.0) {
            guard await DictationPermissions.requestSpeechRecognition() else { throw DictationError.speechRecognitionDenied }
        }

        let source = MicrophoneSource()
        let stream = try source.start()
        let started = ContinuousClock.now
        let watcher = Task.detached { await MicrophoneWatch.watch(stream, since: started) }

        // Let the meeting's microphone settle, so what follows is measured against a steady state.
        let lead = 3.0
        try? await Task.sleep(for: .seconds(lead))

        var heard = ""
        var dictationStartedAfter: Double?
        var dictationFailure: String?
        var engine: (any DictationEngine)?
        if options.dictates {
            let next = Dictation.makeEngine()
            let begun = ContinuousClock.now
            do {
                try await next.start(
                    locale: options.locale,
                    onStatus: { status in print("dictation status: \(status)") },
                    onUpdate: { transcript in heard = transcript.text },
                    onFinish: { failure in if let failure { dictationFailure = failure } }
                )
                dictationStartedAfter = Self.seconds(ContinuousClock.now - begun)
                engine = next
            } catch {
                dictationFailure = error.localizedDescription
            }
        }

        if let voice = options.voice { Self.play(voice, volume: options.voiceVolume) }
        let remaining = max(options.seconds - lead - (dictationStartedAfter ?? 0) - 3, 1)
        try? await Task.sleep(for: .seconds(remaining))

        let stopBegan = ContinuousClock.now
        await engine?.stop()
        let stopTook = Self.seconds(ContinuousClock.now - stopBegan)
        // After dictation has ended, the meeting's microphone must still be delivering.
        try? await Task.sleep(for: .seconds(2))
        source.stop()
        let result = await watcher.value

        print("device:            \(source.info.deviceName ?? "unknown")   format: \(source.info.format ?? "unknown")")
        print("run:               \(String(format: "%.1f", result.wallSeconds)) s, dictation \(options.dictates ? "on" : "off")")
        print("buffers:           \(result.buffers)   audio delivered: \(String(format: "%.2f", result.audioSeconds)) s")
        print("delivery:          \(String(format: "%.1f", result.audioSeconds / max(result.wallSeconds, 0.001) * 100)) % of the clock")
        print("largest gap:       \(Int(result.largestGap * 1000)) ms between buffers (a buffer is about 85 ms)")
        print("gaps over 250 ms:  \(result.gapsOver250)")
        print("restarts/failures: \(result.statuses.filter { $0.contains("restarting") }.count) / \(result.statuses.filter { $0.contains("failed") }.count)")
        if options.dictates {
            print("dictation:         started after \(dictationStartedAfter.map { String(format: "%.2f s", $0) } ?? "never"), stop took \(String(format: "%.2f s", stopTook))")
            if let dictationFailure { print("dictation failed:  \(dictationFailure)") }
            print("heard:             \(heard.isEmpty ? "(nothing)" : heard)")
        }
        let disturbed = result.statuses.contains { $0.contains("restarting") || $0.contains("failed") } || result.gapsOver250 > 0
        print(disturbed ? "DISTURBED" : "UNDISTURBED")
    }

    /// Plays a sound from another process, quietly. The meeting's microphone and the dictation both
    /// hear it through the speakers, the way they would hear a voice.
    private static func play(_ file: URL, volume: Double) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        process.arguments = ["-v", String(volume), file.path]
        try? process.run()
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

/// What the meeting's microphone source delivered, counted off its event stream.
private enum MicrophoneWatch {
    struct Result: Sendable {
        var buffers = 0
        var audioSeconds = 0.0
        var wallSeconds = 0.0
        var largestGap = 0.0
        var gapsOver250 = 0
        var statuses: [String] = []
    }

    static func watch(_ stream: AsyncStream<AudioSourceEvent>, since started: ContinuousClock.Instant) async -> Result {
        var result = Result()
        var lastHostTime: UInt64?
        let ticksPerSecond = Double(HostClock.ticks(forSeconds: 1))
        for await event in stream {
            switch event {
            case .chunk(let chunk):
                result.buffers += 1
                let format = chunk.buffer.format
                result.audioSeconds += Double(chunk.buffer.frameLength) / format.sampleRate
                if let last = lastHostTime, chunk.hostTime > last {
                    let gap = Double(chunk.hostTime - last) / ticksPerSecond
                    result.largestGap = max(result.largestGap, gap)
                    if gap > 0.25 { result.gapsOver250 += 1 }
                }
                lastHostTime = chunk.hostTime
            case .status(let status):
                let line = "\(status)"
                result.statuses.append(line)
                let at = ContinuousClock.now - started
                print(String(format: "microphone status at %.1f s: ", Double(at.components.seconds) + Double(at.components.attoseconds) / 1e18) + line)
            }
        }
        let wall = ContinuousClock.now - started
        result.wallSeconds = Double(wall.components.seconds) + Double(wall.components.attoseconds) / 1e18
        return result
    }
}
