import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import TaskBarCore

/// What this process has used: the figures `--screen-record` reports for "light by design".
enum OwnProcessUsage {
    /// User and system CPU seconds of this process so far.
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// The most memory this process has held at once. On macOS `ru_maxrss` is in bytes.
    static func peakMegabytes() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_maxrss) / 1_048_576
    }

    /// Memory held right now.
    static func residentMegabytes() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}

/// What `ScreenRecorder.finishingProgress` said while the file was being made.
@MainActor
private final class ProgressLog {
    var values: [Double] = []
}

/// One `--screen-record`: records for real through `ScreenRecorder` and prints what came out.
@available(macOS 15.0, *)
@MainActor
final class ScreenRecordRun {
    private let options: ScreenRecordOptions
    private var endedResult: ScreenRecordingResult?
    private var interrupted = false
    private var interruptSource: DispatchSourceSignal?
    private var voicePlayer: AVAudioPlayer?

    init(options: ScreenRecordOptions) {
        self.options = options
    }

    private struct Plan {
        var target: CaptureTarget
        var patch: CGRect?
        var includesOwnWindows: Bool
    }

    func run() async throws {
        try ScreenRecordingReports.requireBundle("--screen-record")
        print("screen recording:  \(ScreenCapturer.isPermitted ? "allowed" : "not allowed")")
        try ScreenCapturer.requestAccessIfNeeded()

        let pattern = options.pattern
            ? RecordingPatternWindow(size: options.patternSize ?? RecordingPatternWindow.defaultSize, isStill: options.patternStill)
            : nil
        await pattern?.showAndWait()
        defer { pattern?.close() }

        let plan = try await makePlan(pattern: pattern)
        let (folder, destination, isTemporary) = try makeDestination()
        defer { if isTemporary, !options.keeps { try? FileManager.default.removeItem(at: folder) } }

        let recordingOptions = ScreenRecordingOptions(
            capturesSystemAudio: !options.withoutAudio,
            capturesMicrophone: !options.withoutMicrophone,
            framesPerSecond: options.framesPerSecond,
            codec: options.codec,
            detail: options.compact ? .compact : .sharp,
            showsCursor: !options.withoutCursor,
            includesOwnWindows: plan.includesOwnWindows
        )
        // A window recording hears only the audio of the window's own application, so the pattern's
        // clicks are heard only if this process's sound is not left out.
        let recorder = ScreenRecorder(
            target: plan.target, options: recordingOptions, destination: destination, capturesOwnAudio: pattern != nil
        )
        if options.usesBGRA { recorder.tuning.pixelFormat = kCVPixelFormatType_32BGRA }
        if let seconds = options.keyframeSeconds, seconds > 0 { recorder.tuning.keyframeSeconds = seconds }
        recorder.tuning.levelsMicrophone = !options.withoutLeveler
        recorder.tuning.dropsMicrophoneAfter = options.dropMicrophoneAfter
        if let megabits = options.megabitsPerSecond, megabits > 0 { recorder.tuning.bitsPerSecond = Int(megabits * 1_000_000) }
        if let gigabytes = options.diskReserveGigabytes { recorder.tuning.diskReserve = Int64(gigabytes * Double(RecordingDiskGuard.gigabyte)) }
        if let seconds = options.finishLimitSeconds { recorder.tuning.writerFinishLimit = .seconds(seconds) }
        if let seconds = options.slowStart { recorder.tuning.startDelay = .seconds(seconds) }
        recorder.onEnded = { [weak self] result in self?.endedResult = result }

        if let delay = options.stopDuringStart {
            try await stopDuringStart(recorder, after: delay, folder: folder)
            return
        }
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        print("microphone:        \(describe(microphone))")
        let residentBefore = OwnProcessUsage.residentMegabytes()
        if options.pausesDuringStart {
            // A pause that arrives while the stream is still starting is kept, and applied when it has.
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                let before = recorder.isPaused
                await recorder.pause()
                print("pause() sent 200 ms into start(): isPaused was \(before), is \(recorder.isPaused), recording yet: \(recorder.isRecording)")
            }
        }
        do {
            try await recorder.start()
        } catch {
            print(error.sentence)
            throw RecordingReportError("the recording could not start: \(error)")
        }
        let hostAfterStart = ScreenRecorderPipeline.hostSeconds()
        guard let resolved = recorder.resolved else { throw RecordingReportError("the recorder started without a target") }
        let partial = destination.deletingLastPathComponent()
            .appendingPathComponent(ScreenRecordingFileNames.partialName(forFinal: destination.lastPathComponent))
        print("")
        print("target:            \(resolved.summary)")
        print("recorded area:     \(resolved.points.width) x \(resolved.points.height) points at scale \(resolved.scale)")
        print("pixel size:        \(resolved.size.width) x \(resolved.size.height) (\(options.compact ? "compact" : "sharp"))")
        print("settings:          \(options.codec.rawValue), \(resolved.framesPerSecond) fps, video budget \(String(format: "%.2f", Double(resolved.bitsPerSecond) / 1e6)) Mbit/s, a keyframe at least every \(String(format: "%g", recorder.tuning.keyframeSeconds)) s or \(recorder.tuning.keyframeFrames ?? RecordingKeyframeRule.maximumFrames(framesPerSecond: resolved.framesPerSecond)) frames, audio \(ScreenRecorderWriter.audioBitrate / 1000) kbit/s AAC")
        print("sources:           system audio \(recordingOptions.capturesSystemAudio ? "on" : "off"), microphone \(recordingOptions.capturesMicrophone ? "on" : "off"), cursor \(recordingOptions.showsCursor ? "on" : "off"), TaskBar's own windows \(plan.includesOwnWindows ? "included" : "left out")")
        print("partial file:      \(partial.path)")
        print("destination:       \(destination.path)")
        let space = RecordingDiskGuard.availability(at: destination.deletingLastPathComponent())
        func gigabytes(_ bytes: Int64?) -> String { bytes.map { String(format: "%.1f GB", Double($0) / 1e9) } ?? "unknown" }
        print("free space:        \(gigabytes(space.plain)) available (volumeAvailableCapacity), \(gigabytes(space.forImportantUsage)) available for important usage (what Finder shows); the recorder's guard uses \(gigabytes(space.usable)) and stops below \(gigabytes(recorder.tuning.diskReserve)) plus the size of the file so far")
        print("App Nap activity:  held while recording: \(recorder.isHoldingActivity ? "yes" : "NO"); activities held by the app now: \(RecordingActivity.liveCount)")
        fflush(stdout)

        let cpuStart = OwnProcessUsage.cpuSeconds()
        let wallStart = ContinuousClock.now
        interruptOnSIGINT()
        startScript(recorder: recorder, wallStart: wallStart, pattern: pattern, folder: destination.deletingLastPathComponent())
        if options.patternStill {
            if !options.patternFrozen { pattern?.startBlinking() }
        } else {
            pattern?.startMarking(after: 1)
        }

        while endedResult == nil, !interrupted, options.seconds.map({ elapsed(since: wallStart) < $0 }) ?? true {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let cpuEnd = OwnProcessUsage.cpuSeconds()
        let recordedWall = elapsed(since: wallStart)
        let residentDuring = OwnProcessUsage.residentMegabytes()
        let devices = MicrophoneReport.Devices.read()
        let holdingActivity = recorder.isHoldingActivity
        let flashesShown = pattern?.flashesShown ?? 0
        pattern?.stopMarking()

        let stopStart = ContinuousClock.now
        let stopHost = ScreenRecorderPipeline.hostSeconds()
        let endedByItself = endedResult != nil
        let result: ScreenRecordingResult
        let progress = ProgressLog()
        let watching = Task {
            while !Task.isCancelled {
                if let fraction = recorder.finishingProgress, progress.values.last != fraction { progress.values.append(fraction) }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        if let ended = endedResult {
            result = ended
        } else {
            result = await recorder.stop()
        }
        watching.cancel()
        let stopSeconds = elapsed(since: stopStart)
        print("making the MP4:    progress reported while stop() ran: \(progress.values.isEmpty ? "none (too quick to be seen)" : progress.values.map { String(format: "%.2f", $0) }.joined(separator: " "))")
        // A second stop() is safe and says the same.
        let again = await recorder.stop()
        let stopCPU = OwnProcessUsage.cpuSeconds() - cpuEnd

        printResult(
            result, secondStopMatches: again == result, endedByItself: endedByItself, wall: recordedWall, stopSeconds: stopSeconds, stopCPU: stopCPU,
            cpuSeconds: cpuEnd - cpuStart, resident: (residentBefore, residentDuring),
            expectedFileSeconds: recorder.originHostSeconds.map { origin in
                // From the first picture to the stop, less what was paused after the first picture.
                stopHost - origin - recorder.pauseHistory.removedSeconds(before: stopHost, since: origin)
            }
        )
        MicrophoneReport.show(
            statistics: result.statistics, requested: recordingOptions.capturesMicrophone, levelerEnabled: !options.withoutLeveler, devices: devices
        )
        print("App Nap activity:  held just before stop(): \(holdingActivity ? "yes" : "NO"); after stop(): \(recorder.isHoldingActivity ? "STILL HELD" : "ended"); activities held by the app now: \(RecordingActivity.liveCount)")
        let origin = recorder.originHostSeconds
        print("first picture:     host time \(origin.map { String(format: "%.4f", $0) } ?? "none") s, \(origin.map { String(format: "%+.0f ms", ($0 - hostAfterStart) * 1000) } ?? "n/a") from the moment start() returned; the same in the result's statistics: \(result.statistics.originHostSeconds == origin ? "yes" : "NO")")
        for notice in result.notices { print("NOTICE:            \(notice)") }
        let worth = result.soundNoticesWorthSaying
        print("sound notices:     \(result.soundNotices.count) in all, \(worth.count) worth saying to a person (target is \(result.isWindowRecording ? "a window" : "a display or region"), the Mac's audio was silent for all of it: \(result.hasSilentSystemAudio ? "yes" : "no"))")
        for sentence in worth { print("  to show:         \(sentence)") }
        guard let file = result.file else {
            print("no file: \(result.isLeftForRecovery ? "the recording was left on the disk to be finished at the next launch" : "nothing was recorded").")
            return
        }
        guard !options.skipsReadback else { return }
        print("")
        print("file:              \(file.path)")
        let scans = try await ScreenRecordingReports.printFacts(
            of: file, patch: plan.patch, measuresContent: !options.resizeScript.isEmpty
        )
        if pattern != nil { ScreenRecordingReports.printSync(scans: scans, flashesShown: flashesShown) }
        if !options.pauseWindows.isEmpty {
            RecordingPauseCheck.report(scans: scans, recorder: recorder, firstFlashDue: pattern?.firstFlashDue, flashesShown: flashesShown)
        }
    }

    // MARK: Stop during start

    /// `--stop-during-start`: sends `stop()` while `start()` is still in flight, then watches for a few
    /// seconds and reports whether anything is left recording. A start that was already over when the
    /// stop came is a normal stop and says so, and is not a result.
    private func stopDuringStart(_ recorder: ScreenRecorder, after delay: TimeInterval, folder: URL) async throws {
        let begun = ContinuousClock.now
        let starting = Task { () -> (failure: ScreenRecordingFailure?, returnedAt: ContinuousClock.Instant) in
            do throws(ScreenRecordingFailure) {
                try await recorder.start()
                return (nil, ContinuousClock.now)
            } catch {
                return (error, ContinuousClock.now)
            }
        }
        try? await Task.sleep(for: .seconds(delay))
        let stopAsked = ContinuousClock.now
        let result = await recorder.stop()
        let stopReturned = ContinuousClock.now
        let outcome = await starting.value

        print("")
        print("stop() sent:       \(String(format: "%.3f", seconds(stopAsked - begun))) s after start() was called, returned \(String(format: "%.3f", seconds(stopReturned - stopAsked))) s later")
        let startFinishedFirst = outcome.returnedAt < stopAsked
        print("start():           \(outcome.failure.map { "threw \($0)" } ?? "returned normally") after \(String(format: "%.3f", seconds(outcome.returnedAt - begun))) s\(startFinishedFirst ? " (before the stop was sent)" : "")")
        print("stop() result:     \(result.file == nil ? "no file" : "a file"), reason \(describe(result.reason)), recording now: \(recorder.isRecording)")
        if startFinishedFirst {
            print("the start was over before the stop was sent, so this was a normal stop; use a shorter --stop-during-start.")
            if let file = result.file { try? FileManager.default.removeItem(at: file) }
            return
        }

        // Anything left capturing would show as work and as a growing file.
        let cpuBefore = OwnProcessUsage.cpuSeconds()
        try? await Task.sleep(for: .seconds(3))
        let cpu = OwnProcessUsage.cpuSeconds() - cpuBefore
        let again = await recorder.stop()
        var restart: ScreenRecordingFailure?
        do throws(ScreenRecordingFailure) { try await recorder.start() } catch { restart = error }
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        print("3 s later:         \(String(format: "%.3f", cpu)) s of CPU used by this process; files in the folder: \(left.isEmpty ? "none" : left.joined(separator: ", "))")
        print("stop() again:      \(again == result ? "returned the same result" : "DID NOT return the same result")")
        print("start() again:     \(restart.map { "threw \($0)" } ?? "RETURNED, which it must not")")
        print("onEnded:           \(endedResult == nil ? "not called" : "CALLED, which it must not be for a stop")")

        var problems: [String] = []
        if outcome.failure != .cancelled { problems.append("start() did not throw .cancelled") }
        if result.file != nil { problems.append("stop() returned a file") }
        if recorder.isRecording { problems.append("the recorder says it is recording") }
        if !left.isEmpty { problems.append("files were left in the folder") }
        if cpu > 0.2 { problems.append("the process kept working") }
        if again != result { problems.append("a second stop() differed") }
        if restart == nil { problems.append("start() worked again on a stopped recorder") }
        if endedResult != nil { problems.append("onEnded was called") }
        print(problems.isEmpty ? "PASS: the start was cancelled and nothing is left recording." : "FAIL: \(problems.joined(separator: "; "))")
        if !problems.isEmpty { throw RecordingReportError("a stop during a start left something behind") }
    }

    private func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    // MARK: Plan

    private func makePlan(pattern: RecordingPatternWindow?) async throws -> Plan {
        let content = try await ScreenCapturer.shareableContent()
        func display(_ id: UInt32?) throws -> SCDisplay {
            let wanted = id ?? CGMainDisplayID()
            guard let display = content.displays.first(where: { $0.displayID == wanted }) else {
                throw RecordingReportError("display \(wanted) is not offered by ScreenCaptureKit (see --screen-targets).")
            }
            return display
        }
        func patch(of window: CGRect, in area: CGRect) -> CGRect {
            let box = RecordingPatternWindow.patch
            return CGRect(
                x: (window.minX + box.minX * window.width - area.minX) / area.width,
                y: (window.minY + box.minY * window.height - area.minY) / area.height,
                width: box.width * window.width / area.width,
                height: box.height * window.height / area.height
            )
        }

        let patternFrame = pattern?.captureFrame
        let target: CaptureTarget
        var recorded = CGRect.zero
        var patchRect: CGRect?
        switch options.choice {
        case .display(let id):
            let shown = try display(id)
            target = .display(id: shown.displayID)
            recorded = shown.frame
            patchRect = patternFrame.map { patch(of: $0, in: shown.frame) }
        case .window(let id):
            target = .window(id: id)
            if let pattern, pattern.windowID == id {
                recorded = patternFrame ?? .zero
                patchRect = RecordingPatternWindow.patch
            }
        case .region(let rect, let id):
            let shown = try display(id)
            target = .region(displayID: shown.displayID, rect: rect)
            recorded = rect.offsetBy(dx: shown.frame.minX, dy: shown.frame.minY)
            patchRect = patternFrame.map { patch(of: $0, in: recorded) }
        case nil:
            guard let pattern, let frame = patternFrame else { throw RecordingReportError("there is nothing to record") }
            if options.includesTaskBar {
                // A region around the window, taken from the display it is on: it only holds the
                // pattern if TaskBar's own windows are left in.
                let shown = try display(pattern.displayID)
                let around = frame.insetBy(dx: -24, dy: -24).intersection(shown.frame)
                target = .region(displayID: shown.displayID, rect: around.offsetBy(dx: -shown.frame.minX, dy: -shown.frame.minY))
                recorded = around
                patchRect = patch(of: frame, in: around)
            } else {
                target = .window(id: pattern.windowID)
                recorded = frame
                patchRect = RecordingPatternWindow.patch
            }
        }
        // The pattern is TaskBar's own window: a display or a region only holds it if the app's windows are in.
        let isWindow: Bool
        if case .window = target { isWindow = true } else { isWindow = false }
        let includesOwn = options.includesTaskBar || (pattern != nil && !isWindow)
        return Plan(target: target, patch: patchRect, includesOwnWindows: includesOwn)
    }

    private func makeDestination() throws -> (folder: URL, destination: URL, isTemporary: Bool) {
        if let out = options.out {
            // The folder is the recorder's to make, which is what this exercises.
            return (out.deletingLastPathComponent(), out, false)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("taskbar-screen-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return (folder, ScreenRecorder.destination(in: folder, startedAt: Date(), name: "Test"), true)
    }

    // MARK: While recording

    private func interruptOnSIGINT() {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.interrupted = true }
        }
        source.resume()
        interruptSource = source
    }

    /// What the options ask to happen at given moments of the recording.
    private func startScript(recorder: ScreenRecorder, wallStart: ContinuousClock.Instant, pattern: RecordingPatternWindow?, folder: URL) {
        // Each stretch is asked for twice: the second call finds the recording already in that state
        // and must change nothing, which the count of pauses in the result shows.
        for window in options.pauseWindows {
            Task {
                try? await Task.sleep(until: wallStart.advanced(by: .seconds(window.from)))
                await recorder.pause()
                await recorder.pause()
                print("paused at \(String(format: "%.2f", elapsed(since: wallStart))) s (asked for \(window.from) s); isPaused \(recorder.isPaused), recorded so far \(String(format: "%.2f", recorder.recordedSeconds)) s")
                guard let to = window.to else { return }
                try? await Task.sleep(until: wallStart.advanced(by: .seconds(to)))
                await recorder.resume()
                await recorder.resume()
                print("resumed at \(String(format: "%.2f", elapsed(since: wallStart))) s (asked for \(to) s); isPaused \(recorder.isPaused), recorded so far \(String(format: "%.2f", recorder.recordedSeconds)) s")
            }
        }
        if let delay = options.killAfter {
            Task {
                try? await Task.sleep(for: .seconds(delay))
                print("killing this process now, as a crash would")
                fflush(stdout)
                kill(getpid(), SIGKILL)
            }
        }
        if let at = options.recoverDuring {
            Task {
                try? await Task.sleep(for: .seconds(at))
                let report = await ScreenRecorder.recoverUnfinished(in: folder)
                print("recovery run while recording: recovered \(report.recovered.count), discarded \(report.discarded), failed \(report.failed), left alone \(report.skipped), leftovers removed \(report.scratchRemoved)")
                fflush(stdout)
            }
        }
        if let file = options.voiceFile {
            Task {
                try? await Task.sleep(for: .seconds(options.voiceAt))
                guard let player = try? AVAudioPlayer(contentsOf: file) else {
                    print("the voice file could not be opened")
                    return
                }
                player.volume = Float(options.voiceVolume)
                voicePlayer = player
                print("playing the voice file from this process at volume \(options.voiceVolume) for \(options.voiceSeconds) s")
                player.play()
                try? await Task.sleep(for: .seconds(options.voiceSeconds))
                player.stop()
            }
        }
        if options.playsSound {
            // Another process, because the recorder leaves this one's own sound out.
            Task.detached {
                try? await Task.sleep(for: .seconds(2))
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
                process.arguments = ["-v", "0.15", "/System/Library/Sounds/Glass.aiff"]
                try? process.run()
            }
        }
        if let at = options.closePatternAt, let pattern {
            Task {
                try? await Task.sleep(for: .seconds(at))
                print("closing the pattern window now")
                pattern.close()
            }
        }
        if let window = options.simulatedSleep, let to = window.to {
            // The real notifications, posted in this process: the recorder's observers hear them as they
            // would hear the system's, and nothing is actually put to sleep.
            let center = NSWorkspace.shared.notificationCenter
            schedule(wallStart, window.from, "posting the display-sleep notification") { center.post(name: NSWorkspace.screensDidSleepNotification, object: NSWorkspace.shared) }
            schedule(wallStart, to, "posting the display-wake notification") { center.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared) }
        }
        if let window = options.simulatedLock, let to = window.to {
            schedule(wallStart, window.from, "telling the recorder the Mac was locked") { recorder.noteScreenEvent(.locked) }
            schedule(wallStart, to, "telling the recorder the Mac was unlocked") { recorder.noteScreenEvent(.unlocked) }
        }
        if let pattern {
            for step in options.resizeScript {
                Task {
                    try? await Task.sleep(until: wallStart.advanced(by: .seconds(step.at)))
                    print("resizing the pattern window now (\(String(format: "%.2f", elapsed(since: wallStart))) s), to \(Int(step.size.width)) x \(Int(step.size.height)) points")
                    pattern.resize(to: step.size)
                }
            }
        }
    }

    private func schedule(_ start: ContinuousClock.Instant, _ seconds: TimeInterval, _ what: String, _ action: @escaping @MainActor () -> Void) {
        Task {
            try? await Task.sleep(until: start.advanced(by: .seconds(seconds)))
            print("\(what) at \(String(format: "%.2f", elapsed(since: start))) s")
            action()
        }
    }

    private func elapsed(since start: ContinuousClock.Instant) -> TimeInterval {
        let duration = ContinuousClock.now - start
        return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    // MARK: Report

    private func printResult(
        _ result: ScreenRecordingResult, secondStopMatches: Bool, endedByItself: Bool, wall: TimeInterval, stopSeconds: TimeInterval, stopCPU: Double,
        cpuSeconds: Double, resident: (before: Double, during: Double), expectedFileSeconds: TimeInterval?
    ) {
        let statistics = result.statistics
        print("")
        print("ended:             \(endedByItself ? "by itself" : "by stop()"): \(describe(result.reason))")
        print("                   \"\(result.reason.sentence)\"")
        print("second stop():     \(secondStopMatches ? "returned the same result" : "DID NOT return the same result")")
        print("recorded for:      \(String(format: "%.2f", wall)) s of wall-clock time; stop() took \(String(format: "%.2f", stopSeconds)) s (\(String(format: "%.2f", stopCPU)) s of CPU) to make the file")
        print("pictures:          \(statistics.framesWritten) written, \(statistics.framesDropped) dropped (encoder behind or time not moving forward), \(statistics.framesSkipped) without a picture (skipped; statuses seen \(statistics.skippedStatuses))   = \(String(format: "%.1f", wall > 0 ? Double(statistics.framesWritten) / wall : 0)) per second")
        print("system audio:     \(describe(result.systemAudio)): \(String(format: "%.2f", statistics.systemAudioSeconds)) s received, peak \(describePeak(statistics.systemAudioPeak))")
        print("microphone:       \(describe(result.microphone)): \(String(format: "%.2f", statistics.microphoneSeconds)) s received, peak \(describePeak(statistics.microphonePeak))")
        print("placed on track:   system \(statistics.systemAudioCounters.framesPlaced) of \(statistics.systemAudioCounters.framesReceived) frames received (late \(statistics.systemAudioCounters.framesLate), refused \(statistics.systemAudioCounters.framesRejected), before the first picture \(statistics.systemAudioCounters.framesBeforeStart)); microphone \(statistics.microphoneCounters.framesPlaced) of \(statistics.microphoneCounters.framesReceived) (late \(statistics.microphoneCounters.framesLate), refused \(statistics.microphoneCounters.framesRejected), before the first picture \(statistics.microphoneCounters.framesBeforeStart))")
        print("mixed track:       \(String(format: "%.2f", statistics.mixedSeconds)) s, peak \(describePeak(statistics.mixedPeak)); audio frames dropped as late: \(statistics.lateAudioFrames); jumps in a source's timeline: \(statistics.audioJumps); slowest audio delivery \(String(format: "%.0f", statistics.maximumAudioDelay * 1000)) ms (the track is written \(Int(ScreenRecorderPipeline.mixLatency * 1000)) ms behind the clock)")
        print("cpu while recording: \(String(format: "%.1f", wall > 0 ? cpuSeconds / wall * 100 : 0))% of one core (\(String(format: "%.2f", cpuSeconds)) s in \(String(format: "%.1f", wall)) s; this process only: capture and compositing run in other processes)")
        print("memory:            \(String(format: "%.0f", resident.before)) MB resident before start, \(String(format: "%.0f", resident.during)) MB while recording, \(String(format: "%.0f", OwnProcessUsage.peakMegabytes())) MB peak of the process")
        if result.isMovieInsteadOfMP4 { print("NOTE: the MP4 could not be made, so the file is the QuickTime movie.") }
        if result.hasNoPicture { print("NOTE: the file has no picture.") }
        if result.file != nil {
            let megabytes = Double(result.bytes) / 1_048_576
            print("saved:             \(String(format: "%.2f", megabytes)) MB, \(String(format: "%.3f", result.duration)) s, \(String(format: "%.2f", result.duration > 0 ? megabytes / result.duration * 60 : 0)) MB per minute")
        }
        if statistics.pauseCount > 0 || !options.pauseWindows.isEmpty {
            print("pauses:            \(statistics.pauseCount) made (\(options.pauseWindows.count) planned), \(String(format: "%.2f", statistics.pausedSeconds)) s in all, which is not in the file; \(statistics.framesWhilePaused) pictures arrived while paused and were thrown away")
            if let expected = expectedFileSeconds {
                print("                   first picture to stop, less what was paused after it: \(String(format: "%.2f", expected)) s expected in the file; the file holds \(String(format: "%.2f", result.duration)) s (\(String(format: "%+.0f", (result.duration - expected) * 1000)) ms)")
            }
            if let sentence = result.pauseSentence { print("                   \"\(sentence)\"") }
        }
        if statistics.screenDarkSeconds > 0 {
            print("screen dark:       \(String(format: "%.2f", statistics.screenDarkSeconds)) s of the recording")
        }
        if !statistics.frameGeometries.isEmpty {
            print("frame geometry:    \(statistics.frameGeometries.count) different place(s) of the content in the picture, as the pictures' own attachments say:")
            func rect(_ rect: CGRect?) -> String {
                rect.map { String(format: "(%.1f, %.1f) %.1f x %.1f", $0.minX, $0.minY, $0.width, $0.height) } ?? "none"
            }
            for geometry in statistics.frameGeometries {
                print("                   \(geometry.pictures) pictures: contentRect \(rect(geometry.contentRect)), contentScale \(String(format: "%.4f", geometry.contentScale)), scaleFactor \(geometry.scaleFactor), screenRect \(rect(geometry.screenRect))")
            }
        }
    }

    private func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked yet (the recorder asks when it starts)"
        @unknown default: "unknown"
        }
    }

    private func describe(_ audio: RecordedAudio) -> String {
        switch audio {
        case .notRequested: "off"
        case .recorded: "recorded"
        case .notAllowed: "NOT ALLOWED by macOS, recorded without"
        case .nothingArrived: "NOTHING ARRIVED"
        case .mostlyLost: "MOSTLY LOST (arrived too late to be placed on the track)"
        }
    }

    private func describe(_ reason: ScreenRecordingEndReason) -> String {
        switch reason {
        case .stoppedByPerson: "stoppedByPerson"
        case .stoppedFromSystem: "stoppedFromSystem"
        case .windowClosed: "windowClosed"
        case .displayDisconnected: "displayDisconnected"
        case .diskNearlyFull: "diskNearlyFull"
        case .captureFailed(let text): "captureFailed (\(text))"
        case .writeFailed(let text): "writeFailed (\(text))"
        }
    }

    private func describePeak(_ peak: Float) -> String {
        String(format: "%.1f dBFS (%.4f)", AudioLevel.decibels(fromLinear: peak), peak)
    }
}
