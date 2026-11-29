@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import TaskBarCore

/// Records a display, a window or a region of a display to one video file that plays everywhere:
/// one video track and one audio track in which the Mac's audio and the microphone are already
/// mixed.
///
/// One `SCStream` carries the picture, the Mac's audio and the microphone, so they share a clock.
/// The meeting assistant has a capture of its own (a Core Audio tap and its own microphone
/// engine) and the two do not know about each other.
///
/// The file is written as a fragmented QuickTime movie beside its destination and turned into the
/// MP4 when the recording ends. If the app or the Mac dies first, `recoverUnfinished(in:)`
/// finishes what reached the disk, at most a couple of seconds short of the moment it died.
///
/// A recorder records once: after `stop()`, or after it ended by itself, the next recording needs a
/// new one.
///
/// Not isolated: the integration drives it from the main actor, and its callbacks come from
/// ScreenCaptureKit's threads. All of its state is behind one lock.
@available(macOS 15.0, *)
final class ScreenRecorder: @unchecked Sendable {
    /// What the target resolved to, for the developer commands.
    struct Resolved: Sendable, Equatable {
        var size: RecordingPixelSize
        /// The stretch of screen being recorded, in points, and the scale it is captured at.
        var points: CGSize
        var scale: Double
        var framesPerSecond: Int
        var bitsPerSecond: Int
        /// "display 1", "window 4071" or "region of display 1": no names, which are the person's.
        var summary: String
    }

    /// Choices that change how the capture is made but not what is recorded. The defaults are what
    /// the app uses; the developer commands change them to compare.
    struct Tuning: Sendable {
        /// Video-range 4:2:0, which is what the encoder takes: the capture hands over 1.5 bytes
        /// per pixel instead of 4, and nothing converts it on the way.
        var pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        /// One more than the pipeline needs: it keeps the last picture to hold it at the end.
        var queueDepth = 6
        var keyframeSeconds = 10.0
        /// Replaces what `RecordingBitrateRule` says.
        var bitsPerSecond: Int?
        /// Replaces the free space `RecordingDiskGuard` keeps, to see the guard act.
        var diskReserve = RecordingDiskGuard.reserve
    }

    private enum Phase { case idle, starting, recording, finishing, finished }

    private let target: CaptureTarget
    private let options: ScreenRecordingOptions
    private let destination: URL
    private let capturesOwnAudio: Bool
    var tuning = Tuning()

    private let lock = NSLock()
    private var phase = Phase.idle
    private var startDate: Date?
    private var resolvedTarget: Resolved?
    private var endHandler: (@MainActor @Sendable (ScreenRecordingResult) -> Void)?
    private var finishTask: Task<ScreenRecordingResult, Never>?
    private var stream: SCStream?
    private var pipeline: ScreenRecorderPipeline?
    private var writer: ScreenRecorderWriter?
    private var partialURL: URL?
    private var microphoneWasAllowed = true

    /// `capturesOwnAudio` is for the developer commands: a window recording hears only the audio of
    /// the application that owns the window, so a test pattern drawn by this app can only be heard
    /// if the app's own sound is not left out.
    init(target: CaptureTarget, options: ScreenRecordingOptions, destination: URL, capturesOwnAudio: Bool = false) {
        self.target = target
        self.options = options
        self.destination = destination
        self.capturesOwnAudio = capturesOwnAudio
    }

    /// Told once, on the main actor, when the recording ended by itself: the window was closed,
    /// the display disconnected, the disk is nearly full, macOS stopped it or capture failed. Not
    /// called for a recording ended with `stop()`, which returns the same value.
    var onEnded: (@MainActor @Sendable (ScreenRecordingResult) -> Void)? {
        get { locked { endHandler } }
        set { locked { endHandler = newValue } }
    }

    /// When capture began, for the elapsed time on screen. Nil before `start()` has returned.
    var startedAt: Date? { locked { startDate } }

    var resolved: Resolved? { locked { resolvedTarget } }

    var isRecording: Bool { locked { phase == .recording } }

    /// Where the recording will end up if `name` is what it shows: the first name free in
    /// `folder`, `2026-11-28 1430 Safari.mp4`.
    static func destination(in folder: URL, startedAt: Date, name: String, timeZone: TimeZone = .current) -> URL {
        let base = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: name, timeZone: timeZone)
        return folder.appendingPathComponent(ScreenRecorderFinisher.freeFileName(base: base, in: folder))
    }

    /// Finishes the recordings that a crash left in `folder`. For the app to call at launch.
    static func recoverUnfinished(in folder: URL) async -> RecoveryReport {
        await ScreenRecorderFinisher.recover(in: folder)
    }

    // MARK: Start

    func start() async throws(ScreenRecordingFailure) {
        try begin()
        do {
            try await launch()
        } catch {
            cleanUpAfterFailedStart()
            throw error
        }
    }

    private func begin() throws(ScreenRecordingFailure) {
        lock.lock()
        defer { lock.unlock() }
        // One recording per recorder: after `stop()` the next one needs a new `ScreenRecorder`.
        guard phase == .idle, finishTask == nil else { throw .alreadyRecording }
        phase = .starting
    }

    private func launch() async throws(ScreenRecordingFailure) {
        try await requireScreenRecording()

        let directory = destination.deletingLastPathComponent()
        let partial = directory.appendingPathComponent(ScreenRecordingFileNames.partialName(forFinal: destination.lastPathComponent))
        try checkDestination(directory: directory, partial: partial)

        let content = try await shareableContent()
        let capture = try Self.resolve(target: target, options: options, content: content)
        let microphone = await microphoneAllowance()
        microphoneWasAllowed = microphone

        let size = RecordingPixelRule.size(points: capture.points, scale: capture.scale, detail: options.detail)
        let bitrate = tuning.bitsPerSecond
            ?? RecordingBitrateRule.bitsPerSecond(size: size, framesPerSecond: options.framesPerSecond, codec: options.codec)
        let wantsAudio = options.capturesSystemAudio || (options.capturesMicrophone && microphone)

        let writer: ScreenRecorderWriter
        do {
            try? FileManager.default.removeItem(at: partial)
            writer = try ScreenRecorderWriter(
                url: partial, size: size, framesPerSecond: options.framesPerSecond, codec: options.codec,
                bitsPerSecond: bitrate, keyframeSeconds: tuning.keyframeSeconds, withAudio: wantsAudio
            )
        } catch {
            Log.recording.error("the file could not be started: \(Log.describe(error), privacy: .public)")
            throw .destinationNotWritable
        }

        let pipeline = ScreenRecorderPipeline(
            writer: writer, target: target, framesPerSecond: options.framesPerSecond, partialURL: partial,
            diskReserve: tuning.diskReserve,
            onEnded: { [weak self] reason in self?.endedByItself(reason) }
        )
        let configuration = makeConfiguration(capture: capture, size: size, microphone: microphone)
        let stream = SCStream(filter: capture.filter, configuration: configuration, delegate: pipeline)
        do {
            try stream.addStreamOutput(pipeline, type: .screen, sampleHandlerQueue: pipeline.queue)
            if configuration.capturesAudio {
                try stream.addStreamOutput(pipeline, type: .audio, sampleHandlerQueue: pipeline.queue)
            }
            if configuration.captureMicrophone {
                try stream.addStreamOutput(pipeline, type: .microphone, sampleHandlerQueue: pipeline.queue)
            }
            try await stream.startCapture()
        } catch {
            writer.cancel()
            try? FileManager.default.removeItem(at: partial)
            throw Self.failure(from: error)
        }

        pipeline.startTimer()
        let resolved = Resolved(
            size: size, points: capture.points, scale: capture.scale, framesPerSecond: options.framesPerSecond,
            bitsPerSecond: bitrate, summary: capture.summary
        )
        locked {
            self.stream = stream
            self.pipeline = pipeline
            self.writer = writer
            partialURL = partial
            startDate = Date()
            resolvedTarget = resolved
            phase = .recording
        }
        Log.recording.info("recording started (\(size.width, privacy: .public) x \(size.height, privacy: .public), \(self.options.framesPerSecond, privacy: .public) fps)")
    }

    private func cleanUpAfterFailedStart() {
        locked { phase = .idle }
    }

    @MainActor
    private static func screenRecordingIsAllowed() -> Bool {
        do {
            try ScreenCapturer.requestAccessIfNeeded()
            return true
        } catch {
            return false
        }
    }

    private func requireScreenRecording() async throws(ScreenRecordingFailure) {
        guard await Self.screenRecordingIsAllowed() else { throw .notPermitted }
    }

    private func checkDestination(directory: URL, partial: URL) throws(ScreenRecordingFailure) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isWritableFile(atPath: directory.path)
        else { throw .destinationNotWritable }
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        if let available = values?.volumeAvailableCapacity, !RecordingDiskGuard.canStart(availableBytes: Int64(available)) {
            throw .diskTooFull
        }
    }

    private func shareableContent() async throws(ScreenRecordingFailure) -> SCShareableContent {
        do {
            // Windows on other Spaces are listed too: a window is found by its id wherever it is.
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw Self.failure(from: error)
        }
    }

    /// The microphone is used when it is wanted and macOS allows it, and asked for the first time
    /// it is wanted. When it is not allowed the recording goes on without it.
    private func microphoneAllowance() async -> Bool {
        guard options.capturesMicrophone else { return false }
        return await DictationPermissions.requestMicrophone()
    }

    private func makeConfiguration(capture: Capture, size: RecordingPixelSize, microphone: Bool) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(options.framesPerSecond, 1)))
        configuration.showsCursor = options.showsCursor
        configuration.queueDepth = tuning.queueDepth
        configuration.pixelFormat = tuning.pixelFormat
        // The file says it is Rec. 709; the capture is told to produce exactly that.
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.captureResolution = options.detail == .sharp ? .best : .nominal
        configuration.scalesToFit = true
        configuration.ignoreShadowsSingleWindow = true
        if let rect = capture.sourceRect { configuration.sourceRect = rect }

        configuration.capturesAudio = options.capturesSystemAudio
        configuration.sampleRate = AudioMixer.sampleRate
        configuration.channelCount = AudioMixer.channelCount
        configuration.excludesCurrentProcessAudio = !capturesOwnAudio
        configuration.captureMicrophone = options.capturesMicrophone && microphone
        return configuration
    }

    // MARK: Target

    struct Capture {
        var filter: SCContentFilter
        var points: CGSize
        var scale: Double
        var sourceRect: CGRect?
        var summary: String
    }

    static func resolve(
        target: CaptureTarget, options: ScreenRecordingOptions, content: SCShareableContent
    ) throws(ScreenRecordingFailure) -> Capture {
        func filter(for display: SCDisplay) -> SCContentFilter {
            // TaskBar's own application, which leaves out the popover and the meeting panel together.
            let own = options.includesOwnWindows ? nil : content.applications.first { $0.processID == getpid() }
            return SCContentFilter(display: display, excludingApplications: own.map { [$0] } ?? [], exceptingWindows: [])
        }
        switch target {
        case .display(let id):
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw .targetGone(target) }
            let filter = filter(for: display)
            return Capture(
                filter: filter, points: display.frame.size, scale: Double(filter.pointPixelScale), sourceRect: nil,
                summary: "display \(id)"
            )
        case .region(let id, let rect):
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw .targetGone(target) }
            let bounds = CGRect(origin: .zero, size: display.frame.size)
            let clipped = rect.standardized.intersection(bounds)
            guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { throw .targetGone(target) }
            let filter = filter(for: display)
            return Capture(
                filter: filter, points: clipped.size, scale: Double(filter.pointPixelScale), sourceRect: clipped,
                summary: "region of display \(id)"
            )
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw .targetGone(target) }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            return Capture(
                filter: filter, points: window.frame.size, scale: Double(filter.pointPixelScale), sourceRect: nil,
                summary: "window \(id)"
            )
        }
    }

    /// ScreenCaptureKit's errors, as the failures the app talks about.
    private static func failure(from error: Error) -> ScreenRecordingFailure {
        if let failure = error as? ScreenRecordingFailure { return failure }
        let bridged = error as NSError
        if bridged.domain == SCStreamErrorDomain, bridged.code == ScreenRecordingEndReason.StreamErrorCode.userDeclined {
            return .notPermitted
        }
        Log.recording.error("capture could not start: \(Log.describe(error), privacy: .public)")
        return .captureFailed(bridged.localizedDescription)
    }

    // MARK: Stop

    /// Stops the recording and returns when the file is final. Safe to call again: it returns the
    /// same result.
    func stop() async -> ScreenRecordingResult {
        await beginFinishing(reason: .stoppedByPerson, byItself: false).value
    }

    private func endedByItself(_ reason: ScreenRecordingEndReason) {
        let task = beginFinishing(reason: reason, byItself: true)
        Task { [weak self] in
            let result = await task.value
            guard let self, result.reason == reason, let handler = onEnded else { return }
            await handler(result)
        }
    }

    /// The first caller starts the finishing and the others get the same task. Whichever ends the
    /// recording first decides why it ended.
    private func beginFinishing(reason: ScreenRecordingEndReason, byItself: Bool) -> Task<ScreenRecordingResult, Never> {
        lock.lock()
        defer { lock.unlock() }
        if let finishTask { return finishTask }
        let task = Task { [self] in await finish(reason: reason) }
        finishTask = task
        // A recorder that never started has nothing to finish; one that is starting finishes once
        // it has started.
        if phase == .idle { phase = .finished }
        return task
    }

    private func finish(reason: ScreenRecordingEndReason) async -> ScreenRecordingResult {
        // The moment the recording was asked to stop is where it ends.
        let end = ScreenRecorderPipeline.hostSeconds()
        var waited = 0
        while locked({ phase == .starting }), waited < 500 {
            try? await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        locked { if phase == .recording { phase = .finishing } }
        let (stream, pipeline, writer, partial) = locked { (self.stream, self.pipeline, self.writer, self.partialURL) }
        guard let pipeline, let writer, let partial else {
            return ScreenRecordingResult(
                file: nil, duration: 0, bytes: 0, size: resolved?.size ?? RecordingPixelSize(width: 0, height: 0),
                systemAudio: .notRequested, microphone: .notRequested, reason: reason
            )
        }

        // Stopping a stream that already stopped itself is an error and a no-op.
        try? await stream?.stopCapture()
        let prepared = await pipeline.prepareToFinish(endingAt: end)
        let writeError = await writer.finish(endingAt: prepared.endTime)
        let statistics = prepared.statistics

        let size = resolved?.size ?? RecordingPixelSize(width: 0, height: 0)
        let system = audioOutcome(requested: options.capturesSystemAudio, allowed: true, seconds: statistics.systemAudioSeconds)
        let microphone = audioOutcome(
            requested: options.capturesMicrophone, allowed: microphoneWasAllowed, seconds: statistics.microphoneSeconds
        )

        var result = ScreenRecordingResult(
            file: nil, duration: 0, bytes: 0, size: size, systemAudio: system, microphone: microphone,
            reason: reason, statistics: statistics
        )
        if statistics.framesWritten > 0 || FileManager.default.fileExists(atPath: partial.path) {
            await publish(partial: partial, into: &result, writeError: writeError)
        }
        locked {
            self.stream = nil
            self.pipeline = nil
            self.writer = nil
            phase = .finished
        }
        Log.recording.info("recording finished (\(result.statistics.framesWritten, privacy: .public) pictures, \(result.file == nil ? "no file" : "saved", privacy: .public))")
        return result
    }

    private func audioOutcome(requested: Bool, allowed: Bool, seconds: TimeInterval) -> RecordedAudio {
        guard requested else { return .notRequested }
        guard allowed else { return .notAllowed }
        return seconds > 0 ? .recorded : .nothingArrived
    }

    /// Makes the final file out of the partial movie. Whatever happens the recording is kept: if
    /// the conversion fails the movie itself is the result.
    private func publish(partial: URL, into result: inout ScreenRecordingResult, writeError: Error?) async {
        let directory = destination.deletingLastPathComponent()
        var final = destination
        if FileManager.default.fileExists(atPath: final.path) {
            let base = destination.deletingPathExtension().lastPathComponent
            final = directory.appendingPathComponent(ScreenRecorderFinisher.freeFileName(base: base, in: directory))
        }
        do {
            try await ScreenRecorderFinisher.makeMP4(from: partial, to: final)
            try? FileManager.default.removeItem(at: partial)
            result.file = final
        } catch {
            Log.recording.error("the MP4 could not be made: \(Log.describe(error), privacy: .public)")
            let movie = final.deletingPathExtension().appendingPathExtension("mov")
            if (try? FileManager.default.moveItem(at: partial, to: movie)) != nil {
                result.file = movie
                result.isMovieInsteadOfMP4 = true
            }
        }
        if let file = result.file {
            result.bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)??.int64Value ?? 0
            result.duration = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0
        }
        if let writeError {
            Log.recording.error("the writer reported: \(Log.describe(writeError), privacy: .public)")
        }
    }

    private func locked<Value>(_ body: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
