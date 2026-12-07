import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import TaskBarCore

/// What `--screen-record` was given.
struct ScreenRecordOptions: Sendable {
    enum Choice: Sendable {
        case display(UInt32?)
        case window(UInt32)
        case region(CGRect, display: UInt32?)
    }

    var choice: Choice?
    /// Nil records until interrupted.
    var seconds: TimeInterval?
    var framesPerSecond = 30
    var codec = ScreenRecordingOptions.Codec.h264
    var compact = false
    var withoutMicrophone = false
    var withoutAudio = false
    var withoutCursor = false
    var includesTaskBar = false
    var pattern = false
    var patternSize: CGSize?
    /// The pattern is a page of fine detail that does not move, with a box that blinks twice a second.
    var patternStill = false
    /// With `patternStill`: not even the box blinks, so nothing on the page changes at all.
    var patternFrozen = false
    var killAfter: TimeInterval?
    /// Runs the recovery over the recording's own folder this long into the recording, to show that it
    /// leaves a recording that is being written alone.
    var recoverDuring: TimeInterval?
    /// Sends `stop()` this long after `start()` was called, while it is still in flight, and reports
    /// that nothing is left recording.
    var stopDuringStart: TimeInterval?
    /// Waits this long before the stream starts, to give `--stop-during-start` a start to land in.
    var slowStart: TimeInterval?
    var out: URL?
    var closePatternAt: TimeInterval?
    var resizePatternAt: TimeInterval?
    var playsSound = false
    var usesBGRA = false
    var keyframeSeconds: Double?
    /// Switches the microphone leveler off, to compare a recording with and without it.
    var withoutLeveler = false
    /// Throws the microphone's sound away this far into the recording, as a microphone that died would.
    var dropMicrophoneAfter: TimeInterval?
    /// Plays this file from this process while recording. The recorder leaves this process's own sound
    /// out of the Mac's audio, so the microphone is the only one to hear it: a stand-in for a voice.
    var voiceFile: URL?
    var voiceVolume = 0.2
    var voiceAt: TimeInterval = 2
    var voiceSeconds: TimeInterval = 10
    var megabitsPerSecond: Double?
    var diskReserveGigabytes: Double?
    /// Replaces how long `stop()` waits for the file to close, in seconds, to see it give up.
    var finishLimitSeconds: Double?
    var keeps = false
    /// Leaves out reading the file back, which is the longest part of a short run.
    var skipsReadback = false
    /// Pauses the recording over these stretches, in seconds after it started.
    var pauseWindows: [PauseWindow] = []
    /// Asks for a pause while `start()` is still in flight, to see it kept and applied.
    var pausesDuringStart = false
    /// Resizes the pattern window to these sizes at these seconds after the recording started.
    var resizeSteps: [ResizeStep] = []
    /// Tells the recorder the display slept (the real notification, posted inside this process) or the Mac
    /// was locked (told to the recorder directly, because that notification is system-wide) over this stretch.
    var simulatedSleep: PauseWindow?
    var simulatedLock: PauseWindow?

    struct ResizeStep: Sendable, Equatable {
        var at: TimeInterval
        var size: CGSize
    }

    /// Everything that resizes the pattern window, in order: `--resize-pattern-at`, which makes it wider,
    /// and `--resize-pattern-steps`.
    var resizeScript: [ResizeStep] {
        let single = resizePatternAt.map { [ResizeStep(at: $0, size: CGSize(width: 800, height: 270))] } ?? []
        return (single + resizeSteps).sorted { $0.at < $1.at }
    }

    /// One stretch to pause over. `to` is nil for one that is still going when the recording ends.
    struct PauseWindow: Sendable, Equatable {
        var from: TimeInterval
        var to: TimeInterval?

        /// "3-5,8-9.5,12-": from-to in seconds, in order and apart, only the last open.
        static func parse(_ text: String) -> [PauseWindow]? {
            var windows: [PauseWindow] = []
            for part in text.split(separator: ",", omittingEmptySubsequences: false) {
                let ends = part.split(separator: "-", omittingEmptySubsequences: false)
                guard ends.count == 2, let from = Double(ends[0]), from.isFinite, from >= 0 else { return nil }
                var to: TimeInterval?
                if !ends[1].isEmpty {
                    guard let value = Double(ends[1]), value.isFinite, value > from else { return nil }
                    to = value
                }
                if let last = windows.last {
                    guard let lastEnd = last.to, from > lastEnd else { return nil }
                }
                windows.append(PauseWindow(from: from, to: to))
            }
            return windows.isEmpty ? nil : windows
        }
    }
}

/// The developer commands that record the screen, and the ones that look at what they made.
enum ScreenRecordingCommand: Sendable {
    case targets(showsTitles: Bool)
    case record(ScreenRecordOptions)
    case recover(folder: URL)
    case inspect(file: URL, pattern: Bool)
    case mixCheck
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI.
    case usageError(String)

    static let flags = ["--screen-targets", "--screen-record", "--screen-recover", "--screen-inspect", "--screen-mix-check"]

    /// Only the test pattern puts a window on screen.
    var needsWindowServer: Bool {
        if case .record(let options) = self { return options.pattern }
        return false
    }

    static func parse(_ name: String, options: [String]) -> ScreenRecordingCommand {
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1),
                  !options[index + 1].hasPrefix("--")
            else { return nil }
            return options[index + 1]
        }
        switch name {
        case "--screen-targets":
            return .targets(showsTitles: options.contains("--titles"))
        case "--screen-recover":
            guard let path = value("--screen-recover") else { return .usageError("--screen-recover needs a folder.") }
            return .recover(folder: URL(fileURLWithPath: path, isDirectory: true))
        case "--screen-inspect":
            guard let path = value("--screen-inspect") else { return .usageError("--screen-inspect needs a video file.") }
            return .inspect(file: URL(fileURLWithPath: path), pattern: options.contains("--pattern"))
        case "--screen-mix-check":
            return .mixCheck
        default:
            return parseRecord(options: options, value: value)
        }
    }

    private static func parseRecord(options: [String], value: (String) -> String?) -> ScreenRecordingCommand {
        var parsed = ScreenRecordOptions()

        func number(_ flag: String) throws -> Double? {
            guard options.contains(flag) else { return nil }
            guard let text = value(flag), let number = Double(text), number >= 0, number.isFinite else {
                throw ParseProblem("\(flag) takes a number of seconds, such as \(flag) 10.")
            }
            return number
        }
        do {
            let chosen = ["--display", "--window", "--region"].filter(options.contains)
            if chosen.count > 1 { throw ParseProblem("Choose one of --display, --window and --region.") }
            if options.contains("--display") {
                guard let text = value("--display") else { throw ParseProblem("--display takes a display id or main.") }
                if text == "main" {
                    parsed.choice = .display(nil)
                } else if let id = UInt32(text) {
                    parsed.choice = .display(id)
                } else {
                    throw ParseProblem("--display takes a display id or main, not \"\(text)\".")
                }
            }
            if options.contains("--window") {
                guard let text = value("--window"), let id = UInt32(text) else {
                    throw ParseProblem("--window takes a window id from --screen-targets.")
                }
                parsed.choice = .window(id)
            }
            if options.contains("--region") {
                let parts = (value("--region") ?? "").split(separator: ",").compactMap { Double($0) }
                guard parts.count == 4, parts[2] > 0, parts[3] > 0 else {
                    throw ParseProblem("--region takes x,y,width,height in points of the display, such as --region 100,100,640,360.")
                }
                var display: UInt32?
                if options.contains("--on") {
                    guard let text = value("--on"), let id = UInt32(text) else { throw ParseProblem("--on takes a display id.") }
                    display = id
                }
                parsed.choice = .region(CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]), display: display)
            } else if options.contains("--on") {
                throw ParseProblem("--on goes with --region.")
            }

            parsed.seconds = try number("--seconds")
            parsed.killAfter = try number("--kill-after")
            parsed.recoverDuring = try number("--recover-during")
            parsed.stopDuringStart = try number("--stop-during-start")
            parsed.slowStart = try number("--slow-start")
            parsed.closePatternAt = try number("--close-pattern-at")
            parsed.resizePatternAt = try number("--resize-pattern-at")
            if options.contains("--fps") {
                guard let text = value("--fps"), let fps = Int(text), ScreenRecordingPreferences.frameRates.contains(fps) else {
                    throw ParseProblem("--fps takes 15, 30 or 60.")
                }
                parsed.framesPerSecond = fps
            }
            if options.contains("--codec") {
                guard let text = value("--codec"), let codec = ScreenRecordingOptions.Codec(rawValue: text) else {
                    throw ParseProblem("--codec takes h264 or hevc.")
                }
                parsed.codec = codec
            }
            if options.contains("--out") {
                guard let text = value("--out") else { throw ParseProblem("--out needs a file name, such as --out recording.mp4.") }
                parsed.out = URL(fileURLWithPath: text)
            }
            parsed.compact = options.contains("--compact")
            parsed.withoutMicrophone = options.contains("--no-mic")
            parsed.withoutAudio = options.contains("--no-audio")
            parsed.withoutCursor = options.contains("--no-cursor")
            parsed.includesTaskBar = options.contains("--include-taskbar")
            parsed.pattern = options.contains("--pattern")
            if options.contains("--pattern-size") {
                let parts = (value("--pattern-size") ?? "").split(separator: "x").compactMap { Double($0) }
                guard parts.count == 2, parts[0] >= 120, parts[1] >= 80 else {
                    throw ParseProblem("--pattern-size takes a size in points, such as --pattern-size 1280x720.")
                }
                parsed.patternSize = CGSize(width: parts[0], height: parts[1])
            }
            parsed.patternFrozen = options.contains("--pattern-frozen")
            parsed.patternStill = options.contains("--pattern-still") || parsed.patternFrozen
            if parsed.patternStill, !parsed.pattern { throw ParseProblem("--pattern-still and --pattern-frozen go with --pattern.") }
            parsed.playsSound = options.contains("--play-sound")
            parsed.keeps = options.contains("--keep")
            parsed.skipsReadback = options.contains("--no-readback")
            parsed.usesBGRA = value("--tune") == "bgra"
            parsed.keyframeSeconds = try number("--tune-keyframes")
            parsed.withoutLeveler = options.contains("--tune-no-leveler")
            parsed.dropMicrophoneAfter = try number("--tune-drop-mic-after")
            if options.contains("--play-voice") {
                guard let path = value("--play-voice"), FileManager.default.isReadableFile(atPath: path) else {
                    throw ParseProblem("--play-voice takes an audio file that can be read.")
                }
                parsed.voiceFile = URL(fileURLWithPath: path)
            }
            if options.contains("--voice-volume") {
                guard let text = value("--voice-volume"), let volume = Double(text), (0...1).contains(volume) else {
                    throw ParseProblem("--voice-volume takes a number from 0 to 1.")
                }
                parsed.voiceVolume = volume
            }
            parsed.voiceAt = try number("--voice-at") ?? parsed.voiceAt
            parsed.voiceSeconds = try number("--voice-seconds") ?? parsed.voiceSeconds
            parsed.megabitsPerSecond = try number("--tune-bitrate")
            parsed.diskReserveGigabytes = try number("--tune-disk-reserve")
            parsed.finishLimitSeconds = try number("--tune-finish-limit")
            if options.contains("--pause") {
                guard let text = value("--pause"), let windows = ScreenRecordOptions.PauseWindow.parse(text) else {
                    throw ParseProblem("--pause takes stretches in seconds after the start, such as --pause 3-5,8-9.5 (a last one with no end, such as 12-, stays paused until the recording ends).")
                }
                parsed.pauseWindows = windows
            }
            parsed.pausesDuringStart = options.contains("--pause-during-start")
            for flag in ["--simulate-dark", "--simulate-lock"] where options.contains(flag) {
                guard let text = value(flag), let window = ScreenRecordOptions.PauseWindow.parse(text), window.count == 1, window[0].to != nil else {
                    throw ParseProblem("\(flag) takes one stretch in seconds after the start, such as \(flag) 3-14.")
                }
                if flag == "--simulate-dark" { parsed.simulatedSleep = window[0] } else { parsed.simulatedLock = window[0] }
            }
            if options.contains("--resize-pattern-steps") {
                var steps: [ScreenRecordOptions.ResizeStep] = []
                for part in (value("--resize-pattern-steps") ?? "").split(separator: ",") {
                    let halves = part.split(separator: ":")
                    let size = halves.count == 2 ? halves[1].split(separator: "x").compactMap { Double($0) } : []
                    guard halves.count == 2, let at = Double(halves[0]), at >= 0, size.count == 2, size[0] >= 120, size[1] >= 80 else {
                        throw ParseProblem("--resize-pattern-steps takes seconds:WxH steps, such as --resize-pattern-steps 3:800x270,6:240x135.")
                    }
                    steps.append(.init(at: at, size: CGSize(width: size[0], height: size[1])))
                }
                parsed.resizeSteps = steps
            }

            if parsed.choice == nil, !parsed.pattern {
                throw ParseProblem("--screen-record needs --display <id>|main, --window <id>, --region <x,y,w,h> or --pattern.")
            }
            if parsed.closePatternAt != nil || !parsed.resizeScript.isEmpty, !parsed.pattern {
                throw ParseProblem("--close-pattern-at, --resize-pattern-at and --resize-pattern-steps go with --pattern.")
            }
        } catch let problem as ParseProblem {
            return .usageError(problem.message)
        } catch {
            return .usageError(error.localizedDescription)
        }
        return .record(parsed)
    }

    private struct ParseProblem: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
}

struct RecordingReportError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// The output of the screen recording commands. Like the other developer reports, each prints
/// the facts it found with the code the app runs. The ones that record need the bundled app, so
/// that macOS asks on behalf of TaskBar and not of the terminal.
@MainActor
enum ScreenRecordingReports {
    static func run(_ command: ScreenRecordingCommand) async throws {
        switch command {
        case .targets(let showsTitles): try await targets(showsTitles: showsTitles)
        case .record(let options):
            guard #available(macOS 15.0, *) else { throw RecordingReportError("Screen recording needs macOS 15 or later.") }
            try await ScreenRecordRun(options: options).run()
        case .recover(let folder):
            guard #available(macOS 15.0, *) else { throw RecordingReportError("Screen recording needs macOS 15 or later.") }
            try await recover(folder: folder)
        case .inspect(let file, let pattern): try await inspect(file: file, pattern: pattern)
        case .mixCheck: try mixCheck()
        case .usageError(let message): throw DeveloperUsageError(message: message)
        }
    }

    static func requireBundle(_ flag: String) throws {
        guard AppBundle.isBundled else {
            throw DeveloperUsageError(
                message: "\(flag) needs the bundled app, so that the Screen Recording and microphone prompts name TaskBar and not the terminal. Build it with scripts/build.sh, then run: open -W -n dist/TaskBar.app --stdout out.txt --stderr err.txt --args \(flag) ..."
            )
        }
    }

    // MARK: --screen-targets

    private static func targets(showsTitles: Bool) async throws {
        try requireBundle("--screen-targets")
        print("screen recording:  \(ScreenCapturer.isPermitted ? "allowed" : "not allowed")")
        try ScreenCapturer.requestAccessIfNeeded()
        let content = try await ScreenCapturer.shareableContent()
        let main = CGMainDisplayID()
        print("displays:")
        for display in content.displays {
            let scale = SCContentFilter(display: display, excludingWindows: []).pointPixelScale
            print("  id \(display.displayID)  \(ScreenCapturer.name(ofDisplay: display.displayID))\(display.displayID == main ? " (main)" : "")  frame \(describe(display.frame))  scale \(scale)  \(display.width) x \(display.height) points")
        }
        print("windows (on screen, layer 0):")
        for window in content.windows where window.windowLayer == 0 && window.isOnScreen && window.frame.width > 40 && window.frame.height > 40 {
            let title = showsTitles ? "  \"\(window.title ?? "")\"" : ""
            print("  id \(window.windowID)  \(window.owningApplication?.applicationName ?? "?")  frame \(describe(window.frame))\(title)")
        }
    }

    static func describe(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
    }

    // MARK: --screen-inspect

    private static func inspect(file: URL, pattern: Bool) async throws {
        guard FileManager.default.isReadableFile(atPath: file.path) else {
            throw RecordingReportError("cannot read \(file.path)")
        }
        print("file:              \(file.path)")
        let scans = try await printFacts(of: file, patch: pattern ? RecordingPatternWindow.patch : nil)
        if pattern {
            print("")
            printSync(scans: scans, flashesShown: nil)
        }
    }

    /// The file's facts, then the proof that it decodes. Returns the scans for the callers that
    /// go on to compare them.
    @discardableResult
    static func printFacts(of file: URL, patch: CGRect?, measuresContent: Bool = false) async throws -> (video: VideoScan, audio: AudioScan?) {
        let facts = try await MovieAnalysis.facts(of: file)
        print("size:              \(facts.bytes) bytes (\(String(format: "%.2f", Double(facts.bytes) / 1_048_576)) MB)")
        print("playable:          \(facts.isPlayable ? "yes" : "NO")")
        print("duration:          \(String(format: "%.3f", facts.seconds)) s")
        print("top-level atoms:   \(facts.layout.summary)")
        print("fragmented:        \(facts.layout.isFragmented ? "YES (has moof atoms)" : "no")   moov first: \(facts.layout.hasMovieHeaderFirst ? "yes" : "no")   truncated: \(facts.layout.isTruncated ? "YES" : "no")")
        for track in facts.tracks {
            switch track.kind {
            case "video":
                print("video track:       \(track.codec) \(track.width ?? 0) x \(track.height ?? 0), \(String(format: "%.1f", track.framesPerSecond ?? 0)) fps nominal, \(String(format: "%.3f", track.seconds)) s, \(Int(track.bitsPerSecond / 1000)) kbit/s")
                if let colour = track.colour { print("                   \(colour)") }
            case "audio":
                print("audio track:       \(track.codec) \(Int(track.sampleRate ?? 0)) Hz, \(track.channels ?? 0) ch, \(String(format: "%.3f", track.seconds)) s, \(Int(track.bitsPerSecond / 1000)) kbit/s")
            default:
                print("\(track.kind) track:  \(track.codec), \(String(format: "%.3f", track.seconds)) s")
            }
        }
        if facts.seconds > 0 {
            print("megabytes/minute:  \(String(format: "%.2f", Double(facts.bytes) / 1_048_576 / facts.seconds * 60))")
        }

        let video = await MovieAnalysis.scanVideo(of: file, patch: patch, measuresContent: measuresContent)
        print("decoded:           \(video.framesDecoded) of \(video.framesInTrack) pictures, from \(String(format: "%.3f", video.firstTime)) to \(String(format: "%.3f", video.lastTime)) s, longest gap between pictures \(String(format: "%.3f", video.longestGap)) s\(video.error.map { "   ERROR: \($0)" } ?? "")")
        let keyframes = video.keyframes
        let gap = keyframes.longestGap.map { String(format: "%.2f s", $0) } ?? "n/a (fewer than two)"
        let lastKeyframe = keyframes.last.map { String(format: "%.2f", $0) } ?? "n/a"
        print("keyframes:         \(keyframes.count) in \(video.framesInTrack) pictures; longest gap between two of them \(gap); the last at \(lastKeyframe) s of \(String(format: "%.2f", facts.seconds)) s")
        let probes = await MovieAnalysis.probeSeeks(of: file, fractions: [0.1, 0.3, 0.5, 0.7, 0.9])
        if !probes.isEmpty {
            let list = probes.map { probe in
                let first = probe.firstPicture.map { String(format: "%.2f", $0) } ?? "none"
                return "\(String(format: "%.1f", probe.requested)) s -> picture at \(first) s, \(probe.picturesDecoded) decoded in \(String(format: "%.0f", probe.milliseconds)) ms\(probe.error.map { " ERROR: \($0)" } ?? "")"
            }
            let seeks = probes.allSatisfy { $0.error == nil && $0.picturesDecoded > 0 }
            print("seeks:             \(seeks ? "every jump decodes" : "A JUMP FAILED"): \(list.joined(separator: "; "))")
        }
        if let first = video.firstContent, let last = video.lastContent {
            func box(_ rect: CGRect) -> String {
                String(format: "x %.2f-%.2f, y %.2f-%.2f", rect.minX, rect.maxX, rect.minY, rect.maxY)
            }
            print("not black:         first picture \(box(first)); last picture \(box(last)) (fractions of the picture)")
            // Where the content is, twice a second: centred means the left and right margins match, and
            // so do the top and bottom.
            let timeline = video.contentTimeline.compactMap { entry -> String? in
                guard let rect = entry.box else { return nil }
                return String(format: "%.1fs x %.2f-%.2f y %.2f-%.2f", entry.time, rect.minX, rect.maxX, rect.minY, rect.maxY)
            }
            if !timeline.isEmpty { print("                   over time: \(timeline.joined(separator: " | "))") }
        }
        var audio: AudioScan?
        if facts.tracks.contains(where: { $0.kind == "audio" }) {
            let scan = await MovieAnalysis.scanAudio(of: file)
            audio = scan
            let perSecond = scan.secondEnergies.map { String(format: "%.0f", AudioLevel.decibels(fromLinear: Float(($0 / Double(AudioMixer.sampleRate * AudioMixer.channelCount)).squareRoot()))) }
            if scan.secondEnergies.count <= 90 { print("audio per second:  RMS in dBFS, one number per second of the file: \(perSecond.joined(separator: " "))") }
            print("audio read back:   \(scan.frames) frames = \(String(format: "%.3f", scan.seconds)) s, peak \(String(format: "%.1f", AudioLevel.decibels(fromLinear: scan.peak))) dBFS (\(String(format: "%.4f", scan.peak))), RMS \(String(format: "%.1f", AudioLevel.decibels(fromLinear: scan.rms))) dBFS\(scan.error.map { "   ERROR: \($0)" } ?? "")")
        }
        return (video, audio)
    }

    /// The audio/video offset of a recording of the test pattern, from the flashes in the pictures
    /// and the clicks in the sound.
    static func printSync(scans: (video: VideoScan, audio: AudioScan?), flashesShown: Int?) {
        print("")
        guard let audio = scans.audio else {
            print("sync:              no audio track, so there is nothing to compare")
            return
        }
        let report = MovieAnalysis.pair(flashes: scans.video.flashes, clicks: audio.clicks)
        print("sync:            \(flashesShown.map { "the window showed \($0) flashes; " } ?? "")\(report.flashes) found in the pictures, \(report.clicks) clicks found in the sound, \(report.offsets.count) paired")
        func milliseconds(_ value: TimeInterval?) -> String { value.map { String(format: "%+.1f ms", $0 * 1000) } ?? "n/a" }
        print("                   offset at the start (mean of the first 5): \(milliseconds(report.mean(first: 5)))   at the end (last 5): \(milliseconds(report.mean(last: 5)))   overall mean: \(milliseconds(report.mean))")
        if let drift = report.driftMillisecondsPerMinute {
            print("                   drift: \(String(format: "%+.2f", drift)) ms per minute")
        }
        if let spread = report.offsets.map(\.offset).min().flatMap({ low in report.offsets.map(\.offset).max().map { ($0 - low) } }) {
            print("                   spread between the best and worst pair: \(String(format: "%.1f", spread * 1000)) ms (a picture lands in a frame of 33 ms at 30 fps, so one pair is only that exact)")
        }
        print("                   positive means the sound comes after the picture. The click is played by this process and captured with the window, and the flash is timed by the display link: both add a constant, which is the same at the start and at the end.")
    }

    // MARK: --screen-recover

    @available(macOS 15.0, *)
    private static func recover(folder: URL) async throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw RecordingReportError("\(folder.path) is not a folder.")
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        print("partial files found: \(ScreenRecordingFileNames.partials(in: names).count)")
        let report = await ScreenRecorder.recoverUnfinished(in: folder)
        print("recovered:           \(report.recovered.count)   discarded (empty): \(report.discarded)   failed (kept, could not be finished): \(report.failed)   left alone: \(report.skipped)   conversion leftovers removed: \(report.scratchRemoved)")
        for recovered in report.recovered {
            print("")
            print("made:              \(recovered.file.path)")
            print("duration:          \(String(format: "%.3f", recovered.duration)) s, \(recovered.bytes) bytes")
            try await printFacts(of: recovered.file, patch: nil)
        }
    }

    // MARK: --screen-mix-check

    /// Feeds the real converter and mixer with synthetic sound in the formats a microphone can
    /// have, changing format in the middle as a device change does, and checks what comes out. A
    /// microphone cannot be switched from a script, so this is the proof of that path.
    private static func mixCheck() throws {
        struct Segment {
            var rate: Double
            var channels: AVAudioChannelCount
            var interleaved: Bool
        }
        let segments = [
            Segment(rate: 48_000, channels: 1, interleaved: true),
            Segment(rate: 16_000, channels: 1, interleaved: true),
            Segment(rate: 44_100, channels: 2, interleaved: false),
            Segment(rate: 48_000, channels: 2, interleaved: false)
        ]
        let amplitude: Float = 0.5
        let seconds = 0.5
        let converter = MixFormatConverter()
        var mixer = AudioMixer(startTime: 1_000)
        var time = 1_000.0
        var failures = 0

        for (index, segment) in segments.enumerated() {
            guard let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: segment.rate, channels: segment.channels, interleaved: segment.interleaved
            ) else { throw RecordingReportError("cannot make the test format") }
            let bufferFrames = AVAudioFrameCount(segment.rate / 100)
            var phase = 0.0
            var produced = 0.0
            var convertedFrames = 0
            while produced < seconds {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: bufferFrames), let data = buffer.floatChannelData else { break }
                buffer.frameLength = bufferFrames
                for frame in 0..<Int(bufferFrames) {
                    let sample = Float(sin(phase)) * amplitude
                    phase += 2 * .pi * 1_000 / segment.rate
                    if segment.interleaved {
                        for channel in 0..<Int(segment.channels) { data[0][frame * Int(segment.channels) + channel] = sample }
                    } else {
                        for channel in 0..<Int(segment.channels) { data[channel][frame] = sample }
                    }
                }
                guard let samples = converter.samples(from: buffer) else {
                    print("part \(index + 1): conversion FAILED")
                    failures += 1
                    break
                }
                mixer.add(samples, from: .microphone, at: time)
                convertedFrames += samples.count / 2
                time += Double(bufferFrames) / segment.rate
                produced += Double(bufferFrames) / segment.rate
            }
            let expected = Int(seconds * 48_000)
            // A sample-rate converter holds a few frames back at the end of what it was given.
            let close = abs(convertedFrames - expected) <= 200
            if !close { failures += 1 }
            print("part \(index + 1): \(Int(segment.rate)) Hz, \(segment.channels) ch, \(segment.interleaved ? "interleaved" : "planar"): \(convertedFrames) frames out for \(expected) expected   \(close ? "ok" : "WRONG LENGTH")")
        }

        let mixed = mixer.drain(upTo: time)
        let frames = mixed.count / 2
        let counters = mixer.counters[.microphone] ?? AudioMixer.SourceCounters()
        print("mixed track: \(frames) frames = \(String(format: "%.3f", Double(frames) / 48_000)) s, jumps \(counters.jumps), late frames \(counters.framesLate), format changes seen \(converter.formatChanges)")
        if converter.formatChanges != segments.count - 1 {
            failures += 1
            print("FORMAT CHANGES NOT SEEN")
        }

        // Each part's level, in both channels: a sine of amplitude 0.5 has an RMS of 0.3535.
        let perPart = frames / segments.count
        for index in 0..<segments.count {
            let from = (index * perPart + 2_000) * 2
            let to = ((index + 1) * perPart - 2_000) * 2
            guard from < to, to <= mixed.count else { continue }
            let slice = Array(mixed[from..<to])
            var left = 0.0
            var right = 0.0
            for frame in 0..<slice.count / 2 {
                left += Double(slice[frame * 2] * slice[frame * 2])
                right += Double(slice[frame * 2 + 1] * slice[frame * 2 + 1])
            }
            let rmsLeft = (left / Double(slice.count / 2)).squareRoot()
            let rmsRight = (right / Double(slice.count / 2)).squareRoot()
            let ok = abs(rmsLeft - 0.3535) < 0.02 && abs(rmsRight - 0.3535) < 0.02
            if !ok { failures += 1 }
            print(String(format: "level in part %d: left %.4f right %.4f (expect 0.3535)   %@", index + 1, rmsLeft, rmsRight, ok ? "ok" : "WRONG LEVEL"))
        }
        failures += LevelerCheck.run()
        print(failures == 0 ? "PASS" : "FAIL (\(failures))")
        if failures > 0 { throw RecordingReportError("the audio conversion check failed") }
    }
}
