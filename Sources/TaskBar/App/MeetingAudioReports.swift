@preconcurrency import AVFoundation
import Foundation
import Speech
import TaskBarCore

/// The meeting audio commands of `DeveloperCommand`, parsed here so the shared command file only
/// has to route them.
enum MeetingAudioCommand: Sendable {
    case doctor
    case transcribe(MeetingTranscribeOptions)
    case render(journal: URL, applyEchoFilter: Bool)
    case systemAudioCheck(variant: SystemAudioVariant, seconds: TimeInterval)
    case micCheck(seconds: TimeInterval)
    case record(seconds: TimeInterval, language: MeetingLanguage, out: URL?)
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI,
    /// which is what an unparsed flag does.
    case usageError(String)

    static let flags = [
        "--meeting-doctor", "--meeting-transcribe", "--meeting-render",
        "--system-audio-check", "--mic-check", "--meeting-record"
    ]

    static func parse(_ name: String, options: [String]) -> MeetingAudioCommand {
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1) else { return nil }
            return options[index + 1]
        }
        func language(_ flag: String) -> Result<MeetingLanguage?, UsageProblem> {
            guard let text = value(flag) else { return .success(nil) }
            guard let language = MeetingLanguage(rawValue: text) else {
                return .failure(UsageProblem("\(flag) takes pt-BR or en-US, not \"\(text)\"."))
            }
            return .success(language)
        }
        func number(_ flag: String) -> Result<Double?, UsageProblem> {
            guard let text = value(flag) else { return .success(nil) }
            guard let number = Double(text), number >= 0, number.isFinite else {
                return .failure(UsageProblem("\(flag) takes a number of seconds, not \"\(text)\"."))
            }
            return .success(number)
        }

        /// Every value given for a flag that may repeat.
        func values(_ flag: String) -> [String] {
            options.indices.compactMap { index in
                options[index] == flag && options.indices.contains(index + 1) ? options[index + 1] : nil
            }
        }

        do {
            switch name {
            case "--meeting-doctor":
                return .doctor
            case "--meeting-render":
                guard let path = value("--meeting-render") else {
                    throw UsageProblem("--meeting-render needs the path of a segments.jsonl journal.")
                }
                return .render(journal: URL(fileURLWithPath: path), applyEchoFilter: !options.contains("--no-echo-filter"))
            case "--system-audio-check":
                let variant = SystemAudioVariant(rawValue: value("--variant") ?? SystemAudioVariant.a.rawValue)
                guard let variant else { throw UsageProblem("--variant takes a or b.") }
                return .systemAudioCheck(variant: variant, seconds: try number("--seconds").get() ?? 6)
            case "--mic-check":
                return .micCheck(seconds: try number("--seconds").get() ?? 4)
            case "--meeting-record":
                guard let seconds = try number("--seconds").get(), seconds > 0 else {
                    throw UsageProblem("--meeting-record needs --seconds <n>.")
                }
                return .record(
                    seconds: seconds,
                    language: try language("--language").get() ?? .englishUS,
                    out: value("--out").map { URL(fileURLWithPath: $0, isDirectory: true) }
                )
            default:
                guard let me = value("--me") else { throw UsageProblem("--meeting-transcribe needs --me <audio-file>.") }
                let spoken = try language("--language").get() ?? .englishUS
                return .transcribe(MeetingTranscribeOptions(
                    me: URL(fileURLWithPath: me),
                    them: value("--them").map { URL(fileURLWithPath: $0) },
                    language: spoken,
                    themLanguage: try language("--them-language").get() ?? spoken,
                    themOffset: try number("--them-offset").get() ?? 0,
                    realtime: options.contains("--realtime"),
                    transcription: options.contains("--accurate") ? .moreAccurate : .faster,
                    out: value("--out").map { URL(fileURLWithPath: $0, isDirectory: true) },
                    trace: options.contains("--trace"),
                    lostRanges: try values("--drop").map(parseRange),
                    actions: try values("--at").map(ScriptedAction.init(parsing:)),
                    whisper: options.contains("--whisper"),
                    glossary: value("--glossary") ?? "",
                    expectedTerms: (value("--expect") ?? "").split(separator: ",").map {
                        $0.trimmingCharacters(in: .whitespaces)
                    }.filter { !$0.isEmpty }
                ))
            }
        } catch let problem as UsageProblem {
            return .usageError(problem.message)
        } catch {
            return .usageError(error.localizedDescription)
        }
    }

    private static func parseRange(_ text: String) throws -> ClosedRange<TimeInterval> {
        let parts = text.split(separator: "-").compactMap { Double($0) }
        guard parts.count == 2, parts[0] >= 0, parts[0] <= parts[1] else {
            throw UsageProblem("--drop takes a range of seconds such as 8-10, not \"\(text)\".")
        }
        return parts[0]...parts[1]
    }

    struct UsageProblem: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
}

/// Something the developer does to a recording while it runs, at a number of seconds after it
/// started: `--at 5:pause --at 8:resume --at 3:mute --at 9:language-me=en-US`.
/// `restart-me=2` presses the notice's "Restart microphone" twice at once, which is how a double
/// click lands; the number is optional and defaults to one.
struct ScriptedAction: Sendable {
    enum Kind: Sendable {
        case pause, resume, mute, unmute
        case language(MeetingSpeaker?, MeetingLanguage)
        case restart(MeetingSpeaker, concurrent: Int)
    }

    var at: TimeInterval
    var kind: Kind

    init(parsing text: String) throws {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let at = Double(parts[0]), at >= 0 else {
            throw MeetingAudioCommand.UsageProblem("--at takes <seconds>:<action>, such as 5:pause, not \"\(text)\".")
        }
        self.at = at
        switch parts[1] {
        case "pause": kind = .pause
        case "resume": kind = .resume
        case "mute": kind = .mute
        case "unmute": kind = .unmute
        default:
            // language-me=en-US, language-them=pt-BR, language=en-US (both)
            let pieces = parts[1].split(separator: "=", maxSplits: 1).map(String.init)
            if pieces[0] == "restart-me" || pieces[0] == "restart-them" {
                let count = pieces.count == 2 ? Int(pieces[1]) : 1
                guard let count, (1...8).contains(count) else {
                    throw MeetingAudioCommand.UsageProblem("--at restart-me and restart-them take a count from 1 to 8, such as restart-me=2, not \"\(parts[1])\".")
                }
                kind = .restart(pieces[0] == "restart-me" ? .me : .them, concurrent: count)
                return
            }
            guard pieces.count == 2, pieces[0].hasPrefix("language"), let language = MeetingLanguage(rawValue: pieces[1]) else {
                throw MeetingAudioCommand.UsageProblem("--at knows pause, resume, mute, unmute, restart-me[=n], restart-them[=n] and language[-me|-them]=<lang>, not \"\(parts[1])\".")
            }
            let speaker: MeetingSpeaker? = switch pieces[0] {
            case "language-me": .me
            case "language-them": .them
            default: nil
            }
            kind = .language(speaker, language)
        }
    }
}

struct MeetingTranscribeOptions: Sendable {
    var me: URL
    var them: URL?
    var language: MeetingLanguage
    var themLanguage: MeetingLanguage
    var themOffset: TimeInterval
    var realtime: Bool
    /// The recogniser's mode. The app always uses the fast one; the accurate one is only reachable
    /// here, with `--accurate`, to compare them.
    var transcription = TranscriptionSpeed.faster
    var out: URL?
    /// Print every event with its arrival time on stderr, to see where latency comes from.
    var trace = false
    /// Stretches (seconds into each file) that are never delivered, as if the device had stopped.
    var lostRanges: [ClosedRange<TimeInterval>] = []
    var actions: [ScriptedAction] = []
    /// Run with Whisper rewriting each finished segment, as the setting does, and report it.
    var whisper = false
    /// The glossary the second pass is given, as a preset's would be.
    var glossary = ""
    /// Terms the audio is known to contain: how many each recogniser got right is counted.
    var expectedTerms: [String] = []
}

private struct MeetingCommandError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// The output of the meeting audio commands. Like `DeveloperReports`, each prints what it finds,
/// using the same code the app runs. The three that capture real audio need the bundled app (the
/// permission prompt names the responsible process, which from a terminal would be the terminal),
/// and are run through `open -W -n TaskBar.app --stdout ... --args ...`.
@MainActor
enum MeetingAudioReports {
    static func run(_ command: MeetingAudioCommand) async throws {
        switch command {
        case .doctor: await doctor()
        case .transcribe(let options): try await transcribe(options)
        case .render(let journal, let applyEchoFilter): try render(journal: journal, applyEchoFilter: applyEchoFilter)
        case .systemAudioCheck(let variant, let seconds): try await systemAudioCheck(variant: variant, seconds: seconds)
        case .micCheck(let seconds): try await micCheck(seconds: seconds)
        case .record(let seconds, let language, let out): try await record(seconds: seconds, language: language, out: out)
        case .usageError(let message): throw MeetingCommandError(message)
        }
    }

    // MARK: Doctor

    /// Everything that decides whether a meeting can record, without prompting and without capturing.
    static func doctor() async {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let meetingsAvailable: Bool
        if #available(macOS 26.0, *) { meetingsAvailable = true } else { meetingsAvailable = false }
        print("macOS:        \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)   meetings available: \(meetingsAvailable ? "yes" : "no (needs macOS 26)")")

        if #available(macOS 26.0, *) {
            print("SpeechTranscriber.isAvailable: \(SpeechTranscriber.isAvailable)")
            let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
            for language in MeetingLanguage.allCases {
                guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
                    print("\(language.rawValue):        not supported")
                    continue
                }
                let transcriber = AnalyzerPipeline.makeTranscriber(locale: supported, configuration: .meeting)
                let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
                print("\(language.rawValue):        supported as \(supported.identifier(.bcp47)), model installed: \(installed.contains(supported.identifier(.bcp47)) ? "yes" : "no")   analyzer format: \(format.map(AudioBuffers.describe) ?? "none until the model is installed")")
            }
        }

        if AppBundle.isBundled {
            func present(_ key: String) -> String {
                (Bundle.main.object(forInfoDictionaryKey: key) as? String).map { $0.isEmpty ? "EMPTY" : "present" } ?? "MISSING"
            }
            print("Info.plist:   NSMicrophoneUsageDescription \(present("NSMicrophoneUsageDescription")), NSAudioCaptureUsageDescription \(present("NSAudioCaptureUsageDescription"))")
        } else {
            print("Info.plist:   not checked (not running from a .app bundle)")
        }

        let microphone: String = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not determined yet"
        @unknown default: "unknown"
        }
        print("microphone:   \(microphone)")
        print("system audio: no way to ask without capturing; run --system-audio-check from the bundled app")

        func describe(_ device: AudioDevices.Description?) -> String {
            guard let device else { return "none" }
            return "\(device.name), \(device.sampleRate.map { "\(Int($0.rounded())) Hz" } ?? "unknown rate"), \(device.transport)"
        }
        print("default input:  \(describe(AudioDevices.describeDefault(input: true)))")
        print("default output: \(describe(AudioDevices.describeDefault(input: false)))")
    }

    // MARK: Transcribe

    static func transcribe(_ options: MeetingTranscribeOptions) async throws {
        guard #available(macOS 26.0, *) else { throw MeetingCommandError("Meetings need macOS 26 or later.") }
        for file in [options.me] + (options.them.map { [$0] } ?? []) where !FileManager.default.isReadableFile(atPath: file.path) {
            throw MeetingCommandError("cannot read \(file.path)")
        }

        let folder = try makeFolder(options.out)
        let metrics = MeetingMetrics(realtime: options.realtime, trace: options.trace)
        let me = FileAudioSource(url: options.me, realtime: options.realtime, lostRanges: options.lostRanges)
        let them = options.them.map {
            FileAudioSource(url: $0, realtime: options.realtime, startOffset: options.themOffset, lostRanges: options.lostRanges)
        }
        var languages: [MeetingSpeaker: MeetingLanguage] = [.me: options.language]
        if them != nil { languages[.them] = options.themLanguage }

        let refiner = options.whisper ? try WhisperDeveloper.refiner() : nil
        let recorder = MeetingRecorder(
            setup: MeetingRecorderSetup(
                folder: folder, languages: languages, transcription: options.transcription,
                refiner: refiner, glossary: options.glossary
            ),
            me: me,
            them: them,
            observer: metrics.observer
        )
        FileHandle.standardError.write(Data("output: \(folder.url.path)\n".utf8))
        let started = ContinuousClock.now
        let usage = refiner == nil ? nil : WhisperUsageSampler(service: refiner?.service)
        try await recorder.start()
        usage?.start()
        // What the live view would receive, to check the stream and its rate.
        let snapshots = Task {
            for await snapshot in await recorder.snapshots() { metrics.noteSnapshot(snapshot) }
        }
        // With --trace, what a request made now would send, once a second: the same state and the
        // same formatter the assistant is fed from, so a Me line held back shows as pending.
        let agentTrace = options.trace ? Task {
            var last = ""
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let state = await recorder.transcriptState()
                let update = MeetingTranscriptFormatter.update(
                    segments: state.filtered, cursor: TranscriptCursor(), partials: state.partials, names: SpeakerNames()
                )
                let lines = (update.text ?? "").split(separator: "\n").filter { $0.hasPrefix("[") }
                let mine = lines.filter { $0.contains("] Me:") }.count
                let pending = state.filtered.filter { $0.disposition == .pending }.count
                let line = "agent would send \(lines.count) turn(s) (Me \(mine), Them \(lines.count - mine)), \(pending) segment(s) pending"
                if line != last {
                    last = line
                    FileHandle.standardError.write(Data(String(format: "%7.2f  agent     %@\n", await recorder.elapsed(), line).utf8))
                }
            }
        } : nil
        let script = Task {
            for action in options.actions.sorted(by: { $0.at < $1.at }) {
                try? await Task.sleep(until: started.advanced(by: .seconds(action.at)), clock: .continuous)
                guard !Task.isCancelled else { return }
                switch action.kind {
                case .pause: await recorder.setPaused(true)
                case .resume: await recorder.setPaused(false)
                case .mute: await recorder.setMicrophoneMuted(true)
                case .unmute: await recorder.setMicrophoneMuted(false)
                case .language(let speaker, let language): await recorder.setLanguage(language, for: speaker)
                case .restart(let speaker, let concurrent):
                    await withTaskGroup(of: Void.self) { group in
                        for _ in 0..<concurrent { group.addTask { await recorder.restartSource(speaker) } }
                    }
                }
            }
        }
        await recorder.waitUntilSourcesFinish()
        script.cancel()
        agentTrace?.cancel()
        await usage?.sampleNow()
        let stopStarted = ContinuousClock.now
        await recorder.stop()
        let stopSeconds = Double((ContinuousClock.now - stopStarted).components.seconds)
            + Double((ContinuousClock.now - stopStarted).components.attoseconds) / 1e18
        await snapshots.value
        let state = await recorder.transcriptState()
        metrics.noteAgentView(state.filtered, partials: state.partials)
        let usageReport = usage?.finish()
        try finish(folder: folder, metrics: metrics, wall: ContinuousClock.now - started)
        if let report = await recorder.refinementReport() {
            RefinementReporting.print(
                report, filtered: state.filtered, expectedTerms: options.expectedTerms, usage: usageReport,
                stopSeconds: stopSeconds
            )
        }
    }

    // MARK: Render

    static func render(journal url: URL, applyEchoFilter: Bool) throws {
        let journal = try MeetingJournalReader.read(at: url)
        if journal.discardedLines > 0 {
            FileHandle.standardError.write(Data("warning: \(journal.discardedLines) damaged line(s) skipped\n".utf8))
        }
        let segments = applyEchoFilter
            ? EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil)
            : journal.segments.map { FilteredSegment(segment: $0, disposition: .kept) }
        let text = TranscriptMarkdown.document(
            title: "",
            startedAt: journal.header?.startedAt ?? Date(timeIntervalSince1970: 0),
            timeZone: .current,
            turns: TranscriptAssembler.turns(from: segments),
            markers: journal.markers,
            names: SpeakerNames()
        )
        print(text, terminator: "")
    }

    // MARK: Live captures

    /// Starts the system audio tap for a few seconds while a helper process plays a sound, and
    /// says whether the sound was heard. This is the run behind the app's `Sound check` button:
    /// the window is counted from the first audio, so a start held up by the permission prompt is
    /// waited out and not reported as silence.
    static func systemAudioCheck(variant: SystemAudioVariant, seconds: TimeInterval) async throws {
        try requireBundle("--system-audio-check")
        guard #available(macOS 14.2, *) else { throw MeetingCommandError("System audio capture needs macOS 14.2 or later.") }

        let report = await SoundCheck.run(variant: variant, window: seconds, onListening: {
            FileHandle.standardError.write(Data("audio is flowing: listening for \(Int(seconds)) s\n".utf8))
        })
        if case .couldNotStart(let reason) = report.verdict { throw MeetingCommandError(reason) }
        for status in report.statuses { print("status: \(status)") }
        let (buffers, frames, failures, peak) = (report.buffers, report.frames, report.failures, report.measurement.peak)

        let info = report.info
        print("tap format:        \(info.tapFormat ?? "unknown")")
        print("aggregate rate:    \(info.aggregateSampleRate.map { "\(Int($0.rounded())) Hz" } ?? "unknown")\(rateMismatch(info))")
        print("variant used:      \(info.variant?.rawValue ?? "none") (asked for \(variant.rawValue))")
        print("output device:     \(info.outputDevice ?? "unknown")")
        print("callbacks:         \(info.callbackCount) (\(info.rejectedCount) without a usable buffer)   buffers received: \(buffers)   audio: \(String(format: "%.2f", frames == 0 ? 0 : Double(frames) / max(info.tapSampleRate ?? 1, 1))) s")
        print(info.callbackCount == 0
            ? "waited:            \(String(format: "%.1f", report.measurement.listenedSeconds)) s, and no audio flowed"
            : "listened:          \(String(format: "%.1f", report.measurement.listenedSeconds)) s once audio flowed")
        print("peak:              \(describePeak(peak))")
        let heard = report.verdict.isHeard
        print(heard ? "HEARD" : "SILENT")
        if !heard {
            print(info.callbackCount == 0
                ? "hint: no audio callbacks arrived. Try the other variant (--variant a|b), and check the output device."
                : buffers == 0
                ? "hint: callbacks arrived but none carried audio in the tap's layout. Try the other variant (--variant a|b)."
                : "hint: callbacks arrived but with silence. The permission was probably denied (System Settings > Privacy & Security > Screen & System Audio Recording > System Audio Recording Only), or afplay could not play. The volume and the mute key do not matter.")
            if let failure = failures.first { print("hint: \(failure)") }
        }
    }

    static func micCheck(seconds: TimeInterval) async throws {
        try requireBundle("--mic-check")
        guard await DictationPermissions.requestMicrophone() else { throw DictationError.microphoneDenied }

        let source = MicrophoneSource()
        let stream = try source.start()
        let stopper = Task.detached {
            try? await Task.sleep(for: .seconds(seconds))
            source.stop()
        }

        var buffers = 0
        var peak: Float = 0
        for await event in stream {
            switch event {
            case .chunk(let chunk):
                buffers += 1
                peak = max(peak, AudioBuffers.peak(of: chunk.buffer))
            case .status(let status):
                print("status: \(status)")
            }
        }
        stopper.cancel()

        let info = source.info
        print("device:   \(info.deviceName ?? "unknown")")
        print("format:   \(info.format ?? "unknown")")
        print("buffers:  \(buffers)")
        print("peak:     \(describePeak(peak))")
        print(AudioLevel.isAudible(peak: peak) ? "HEARD" : "SILENT")
        if !AudioLevel.isAudible(peak: peak) { print("hint: speak while it runs; if it stays silent, check the input device and the microphone permission.") }
    }

    /// The real recorder with the live microphone and system audio.
    static func record(seconds: TimeInterval, language: MeetingLanguage, out: URL?) async throws {
        try requireBundle("--meeting-record")
        guard #available(macOS 26.0, *) else { throw MeetingCommandError("Meetings need macOS 26 or later.") }
        guard await DictationPermissions.requestMicrophone() else { throw DictationError.microphoneDenied }

        let folder = try makeFolder(out)
        let metrics = MeetingMetrics(realtime: true, trace: false)
        let recorder = MeetingRecorder(
            setup: MeetingRecorderSetup(folder: folder, languages: [.me: language, .them: language]),
            me: MicrophoneSource(),
            them: SystemAudioSource(),
            observer: metrics.observer
        )
        FileHandle.standardError.write(Data("output: \(folder.url.path)\n".utf8))
        let started = ContinuousClock.now
        try await recorder.start()
        try? await Task.sleep(for: .seconds(seconds))

        var last: MeetingSnapshot?
        for await snapshot in await recorder.snapshots() {
            last = snapshot
            break
        }
        await recorder.stop()
        if let last {
            for speaker in MeetingSpeaker.allCases {
                FileHandle.standardError.write(Data("\(speaker.rawValue) status: \(last.sourceStatus[speaker] ?? "-")\n".utf8))
            }
            FileHandle.standardError.write(Data(String(
                format: "heard system audio: %@ (%.1f s of it delivered)\n", "\(last.heardThem)", last.macAudioSeconds
            ).utf8))
        }
        try finish(folder: folder, metrics: metrics, wall: ContinuousClock.now - started)
    }

    // MARK: Shared

    private static func requireBundle(_ flag: String) throws {
        guard AppBundle.isBundled else {
            throw MeetingCommandError(
                "\(flag) needs the bundled app, so that the permission prompt names TaskBar and not the terminal. Build it with scripts/build.sh, then run: open -W -n dist/TaskBar.app --stdout out.txt --stderr err.txt --args \(flag) ..."
            )
        }
    }

    private static func makeFolder(_ url: URL?) throws -> MeetingFolder {
        let directory = url ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("taskbar-meeting-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        return MeetingFolder(url: directory)
    }

    /// Prints the transcript on stdout and the measurements on stderr, and fails when a source that
    /// had audio produced no text.
    private static func finish(folder: MeetingFolder, metrics: MeetingMetrics, wall: Duration) throws {
        let transcript = (try? String(contentsOf: folder.transcriptFile, encoding: .utf8)) ?? ""
        print(transcript, terminator: "")

        let seconds = Double(wall.components.seconds) + Double(wall.components.attoseconds) / 1e18
        for line in metrics.report(wall: seconds) {
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
        if let silent = metrics.speakerWithoutText() {
            throw MeetingCommandError("\(silent.rawValue) had audio but produced no text")
        }
    }

    private static func describePeak(_ peak: Float) -> String {
        String(format: "%.1f dBFS (%.4f)", AudioLevel.decibels(fromLinear: peak), peak)
    }

    @available(macOS 14.2, *)
    private static func rateMismatch(_ info: SystemAudioSource.Info) -> String {
        guard let tap = info.tapSampleRate, let aggregate = info.aggregateSampleRate, abs(tap - aggregate) > 1 else { return "" }
        return "   MISMATCH with the tap's \(Int(tap)) Hz: the IO block may deliver another rate than the tap format says"
    }
}

/// Latency and load figures for one run of the recorder, gathered from its events.
///
/// A plain nonisolated class: the recorder calls the observer from its own executor.
private final class MeetingMetrics: @unchecked Sendable {
    private struct Figures {
        var segments = 0
        var words = 0
        var firstVolatile: TimeInterval?
        var firstWord: TimeInterval?
        var lags: [TimeInterval] = []
        var dropped: TimeInterval = 0
        var peak: Float = 0
    }

    private let realtime: Bool
    private let trace: Bool
    private let lock = NSLock()
    private var figures: [MeetingSpeaker: Figures] = [:]
    private var snapshotCount = 0
    private var firstSnapshot: TimeInterval?
    private var lastSnapshot: TimeInterval = 0
    private var lastSnapshotTrace: TimeInterval = -10
    private var agentView: String?

    init(realtime: Bool, trace: Bool) {
        self.realtime = realtime
        self.trace = trace
    }

    var observer: @Sendable (MeetingSpeaker, SourceTranscriberEvent, TimeInterval) -> Void {
        { [self] speaker, event, arrivedAt in record(speaker, event, arrivedAt: arrivedAt) }
    }

    private func record(_ speaker: MeetingSpeaker, _ event: SourceTranscriberEvent, arrivedAt: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        if trace, let line = Self.traceLine(event) {
            FileHandle.standardError.write(Data(String(format: "%7.2f  %@  %@\n", arrivedAt, speaker.rawValue, line).utf8))
        }
        var figures = self.figures[speaker, default: Figures()]
        switch event {
        case .volatile(let text):
            if figures.firstVolatile == nil, !text.isEmpty { figures.firstVolatile = arrivedAt }
        case .segment(let segment):
            figures.segments += 1
            figures.words += segment.wordCount
            if figures.firstWord == nil { figures.firstWord = segment.words.first?.start ?? segment.start }
            figures.lags.append(arrivedAt - segment.end)
        case .marker(let marker):
            if marker.kind == .dropped { figures.dropped += marker.seconds ?? 0 }
        case .level(let peak, _):
            figures.peak = max(figures.peak, peak)
        case .finalizedThrough, .status, .problem, .confidence, .speech, .speechSkipped:
            break
        }
        self.figures[speaker] = figures
    }

    /// Levels are left out: they would bury everything else.
    private static func traceLine(_ event: SourceTranscriberEvent) -> String? {
        switch event {
        case .volatile(let text): "volatile  \(text)"
        case .segment(let segment): String(format: "segment   %.2f-%.2f  %@", segment.start, segment.end, segment.text)
        case .finalizedThrough(let time): String(format: "through   %.2f", time)
        case .marker(let marker): "marker    \(marker.kind.rawValue)"
        case .status(let text): "status    \(text)"
        case .problem(let reason): "problem   \(reason ?? "-")"
        case .confidence(_, let mean, _): String(format: "confidence %.3f", mean)
        case .speech(let speech): String(format: "speech     #%d, %d piece(s)", speech.sequence, speech.pieces.count)
        case .speechSkipped(let sequence, let reason): "speech     #\(sequence) not sent: \(reason.rawValue)"
        case .level: nil
        }
    }

    func noteSnapshot(_ snapshot: MeetingSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        snapshotCount += 1
        firstSnapshot = firstSnapshot ?? snapshot.elapsed
        lastSnapshot = snapshot.elapsed
        guard trace, snapshot.elapsed - lastSnapshotTrace >= 2 else { return }
        lastSnapshotTrace = snapshot.elapsed
        func level(_ speaker: MeetingSpeaker) -> String { String(format: "%.2f", snapshot.levels[speaker] ?? 0) }
        // Counted here, from the turns, so the recorder does not do it for every snapshot.
        let segments = snapshot.turns.reduce(0) { $0 + $1.segmentIDs.count }
        let words = snapshot.turns.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        let line = String(
            format: "%7.2f  snapshot  turns %d  segments %d  words %d  levels me %@ them %@  volatile %d/%d chars  paused %@  muted %@  heard them %@  mac audio %.1f s\n",
            snapshot.elapsed, snapshot.turns.count, segments, words, level(.me), level(.them),
            snapshot.volatile[.me]?.count ?? 0, snapshot.volatile[.them]?.count ?? 0,
            "\(snapshot.isPaused)", "\(snapshot.isMicrophoneMuted)", "\(snapshot.heardThem)", snapshot.macAudioSeconds
        )
        FileHandle.standardError.write(Data(line.utf8))
    }

    /// What the meeting agent would see through `transcriptState()`.
    func noteAgentView(_ filtered: [FilteredSegment], partials: [MeetingSpeaker: String]) {
        let hidden = filtered.filter(\.isHidden).count
        let pending = filtered.filter { $0.disposition == .pending }.count
        lock.lock()
        agentView = "agent view: \(filtered.count) segments (\(hidden) hidden as echo, \(pending) pending), \(partials.count) partial(s)"
        lock.unlock()
    }

    func speakerWithoutText() -> MeetingSpeaker? {
        lock.lock()
        defer { lock.unlock() }
        return MeetingSpeaker.allCases.first { speaker in
            guard let figures = figures[speaker] else { return false }
            return AudioLevel.isAudible(peak: figures.peak) && figures.segments == 0
        }
    }

    func report(wall: TimeInterval) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        var lines: [String] = []
        for speaker in MeetingSpeaker.allCases {
            guard let figures = figures[speaker] else { continue }
            let sorted = figures.lags.sorted()
            let median = sorted.isEmpty ? nil : sorted[sorted.count / 2]
            var parts = ["segments \(figures.segments)", "words \(figures.words)"]
            if realtime {
                var first = "n/a"
                if let volatile = figures.firstVolatile, let word = figures.firstWord { first = String(format: "%.2f s", volatile - word) }
                parts.append("first volatile \(first) after the first word")
                parts.append("finalization lag max \(sorted.last.map { String(format: "%.2f s", $0) } ?? "n/a") median \(median.map { String(format: "%.2f s", $0) } ?? "n/a")")
            } else {
                parts.append("latencies n/a (not --realtime)")
            }
            parts.append(String(format: "dropped %.1f s", figures.dropped))
            parts.append(String(format: "peak %.1f dBFS", AudioLevel.decibels(fromLinear: figures.peak)))
            lines.append("\(speaker.rawValue): " + parts.joined(separator: "   "))
        }

        if snapshotCount > 0 {
            let span = max(lastSnapshot - (firstSnapshot ?? 0), 0.001)
            lines.append(String(format: "snapshots: %d over %.1f s (%.1f per second)", snapshotCount, span, Double(snapshotCount) / span))
        }
        if let agentView { lines.append(agentView) }

        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1e6 }
        let cpu = seconds(usage.ru_utime) + seconds(usage.ru_stime)
        // On macOS `ru_maxrss` is in bytes.
        let megabytes = Double(usage.ru_maxrss) / 1_048_576
        lines.append(String(
            format: "wall %.1f s   cpu %.2f s (%.1f%% of one core)   peak memory %.0f MB",
            wall, cpu, wall > 0 ? cpu / wall * 100 : 0, megabytes
        ))
        return lines
    }
}
