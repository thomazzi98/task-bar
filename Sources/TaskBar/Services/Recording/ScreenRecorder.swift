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
/// new one. A `start()` that failed, other than by being stopped, leaves it ready to try again.
///
/// Not isolated: the integration drives it from the main actor, and its callbacks come from
/// ScreenCaptureKit's threads. All of its state is behind one lock, and the rules for what a call
/// does in each phase are `RecordingLifecycle`'s.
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
        /// The longest between keyframes of a screen that does not move, and the cap in frames that
        /// applies under motion (nil: `RecordingKeyframeRule`'s, at the recording's frame rate).
        var keyframeSeconds = RecordingKeyframeRule.maximumSeconds
        var keyframeFrames: Int?
        /// Raises a quiet microphone while the Mac is quiet (`MicrophoneLeveler`).
        var levelsMicrophone = true
        /// Throws away the microphone's buffers this long into the recording, as a microphone that
        /// died would, to see the gap noticed and told.
        var dropsMicrophoneAfter: TimeInterval?
        /// Replaces what `RecordingBitrateRule` says.
        var bitsPerSecond: Int?
        /// Replaces the free space `RecordingDiskGuard` keeps, to see the guard act.
        var diskReserve = RecordingDiskGuard.reserve
        /// Waits this long before the stream is started, so that a stop can be sent while a start is
        /// in flight on purpose. For the developer commands.
        var startDelay: Duration?
        /// Replaces how long `stop()` waits for the file to close, to see it give up.
        var writerFinishLimit = ScreenRecordingLimits.writerFinish
    }

    private let target: CaptureTarget
    private let options: ScreenRecordingOptions
    private let destination: URL
    private let capturesOwnAudio: Bool
    /// Read once, by `start()`: it must not change after `start()` has been called.
    var tuning = Tuning()

    private let lock = NSLock()
    private var lifecycle = RecordingLifecycle()
    private var startDate: Date?
    private var resolvedTarget: Resolved?
    private var endHandler: (@MainActor @Sendable (ScreenRecordingResult) -> Void)?
    private var endingHandler: (@MainActor @Sendable () -> Void)?
    private var finishTask: Task<ScreenRecordingResult, Never>?
    private var stream: SCStream?
    private var pipeline: ScreenRecorderPipeline?
    private var writer: ScreenRecorderWriter?
    private var partialURL: URL?
    private var finalURL: URL?
    private var microphoneWasAllowed = true
    private var conversionProgress: Double?
    /// Held from a successful start until the recording is finished or given up on.
    private var activity: RecordingActivity?
    private var finishedOrigin: TimeInterval?
    /// What the interface can ask while recording: when capture began on the capture clock, and the
    /// pauses so far as the pipeline decided them. The pipeline's own copy is what shapes the file.
    private var startHost: TimeInterval?
    private var endHost: TimeInterval?
    private var livePauses = RecordingPauses()
    private var darkness = ScreenDarkness()
    private var screenWatch: ScreenRecorderScreenWatch?
    private let windowFit = ScreenRecorderWindowFit()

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
    /// the display disconnected, the disk is nearly full, macOS stopped it or capture failed.
    ///
    /// The result reaches the owner by exactly one path. If `stop()` is called after the recording
    /// ended and before this handler has been given the result, `stop()` returns it and this is not
    /// called. A `stop()` that comes after this was called returns the same value again, which is
    /// what makes it safe to call twice. A `start()` that throws never calls this: a recording that
    /// never began has nothing to report, and `start()` has already said why.
    var onEnded: (@MainActor @Sendable (ScreenRecordingResult) -> Void)? {
        get { locked { endHandler } }
        set { locked { endHandler = newValue } }
    }

    /// Told once, on the main actor, at the moment a recording that ended by itself begins to finish its
    /// file, which is as long as the file is big after it ended and well before `onEnded` has the result.
    /// What an interface shows in between (a pause with a Resume that does nothing any more) is out of
    /// date from here. Never called for a recording `stop()` ended, which the caller knows about, nor for
    /// a start that failed.
    var onEnding: (@MainActor @Sendable () -> Void)? {
        get { locked { endingHandler } }
        set { locked { endingHandler = newValue } }
    }

    /// When capture began, for the elapsed time on screen. Nil before `start()` has returned.
    var startedAt: Date? { locked { startDate } }

    var resolved: Resolved? { locked { resolvedTarget } }

    /// When the first picture was captured, in seconds on the host clock (what
    /// `CMClockGetHostTimeClock` reads): the moment the file's own timeline begins, to place the
    /// video exactly against anything else timed on that clock. Nil until the first picture arrives;
    /// kept after the recording ends. It is not `startedAt`: the picture comes a moment before or
    /// after `start()` returns.
    var originHostSeconds: TimeInterval? { locked { pipeline?.originHostSeconds ?? finishedOrigin } }

    /// Whether the App Nap activity is held. For the developer commands, which show that it ends.
    var isHoldingActivity: Bool { locked { activity?.isHeld ?? false } }

    var isRecording: Bool { locked { lifecycle.phase == .recording } }

    // MARK: Pause and resume

    /// Whether the recording is paused, or was asked to be while it was still starting and will be as
    /// soon as it has started. It is true the moment `pause()` is called and false the moment
    /// `resume()` is, so an interface can show it without waiting.
    var isPaused: Bool { locked { lifecycle.isPaused || lifecycle.isPausePending } }

    /// How long has been recorded so far, in seconds: the time since capture began with every pause
    /// taken out, which is the length of the file so far. It stands still while paused, and after the
    /// recording ended it is how long the recording was. Zero before `start()` has returned.
    var recordedSeconds: TimeInterval {
        locked {
            guard let startHost else { return 0 }
            let now = min(ScreenRecorderPipeline.hostSeconds(), endHost ?? .infinity)
            return max(livePauses.recordedSeconds(at: now, since: startHost), 0)
        }
    }

    /// The pauses so far on the capture clock, for the developer commands that check the file against them.
    var pauseHistory: RecordingPauses { locked { livePauses } }

    /// Pauses the recording and returns once nothing more is being written.
    ///
    /// The time paused is cut out of the file: no gap, no frozen stretch. The capture itself goes on
    /// (so resuming is instant and asks nothing of the person), which means macOS's own recording
    /// indicator stays on while paused; what it sends is thrown away apart from the newest picture,
    /// which is kept in memory until the recording goes on.
    ///
    /// Safe in any phase and when repeated, and it never throws: while the recording is starting the
    /// request is kept and applied when it has started, and when the recording is over, or ending,
    /// there is nothing to pause.
    func pause() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            requestPause(continuation)
        }
    }

    /// Goes on after a pause and returns once pictures and sound are being written again. The same rules:
    /// safe in any phase and when repeated; after the recording ended by itself there is nothing to resume.
    func resume() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            requestResume(continuation)
        }
    }

    /// The lifecycle's answer and the pipeline's queue are both touched under the lock, so two calls
    /// reach the queue in the order they were made.
    private func requestPause(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard lifecycle.requestPause() == .pause, let pipeline else {
            continuation.resume()
            return
        }
        pipeline.pause { [weak self] time in
            self?.notePause(at: time)
            continuation.resume()
        }
    }

    private func requestResume(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard lifecycle.requestResume() == .resume, let pipeline else {
            continuation.resume()
            return
        }
        pipeline.resume { [weak self] time in
            self?.noteResume(at: time)
            continuation.resume()
        }
    }

    private func notePause(at time: TimeInterval?) {
        guard let time else { return }
        locked { _ = livePauses.pause(at: time) }
    }

    private func noteResume(at time: TimeInterval?) {
        guard let time else { return }
        locked { _ = livePauses.resume(at: time) }
    }

    /// How far turning the recording into an MP4 has got (0 to 1) while `stop()` is making the file,
    /// and nil when it is not. A long recording takes a while, and this is what a window that says
    /// "saving" can show.
    var finishingProgress: Double? { locked { conversionProgress } }

    /// Where the recording will end up if `name` is what it shows: the first name free in
    /// `folder`, `2026-11-28 1430 Safari.mp4`.
    static func destination(in folder: URL, startedAt: Date, name: String, timeZone: TimeZone = .current) -> URL {
        let base = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: name, timeZone: timeZone)
        return folder.appendingPathComponent(ScreenRecorderFinisher.freeFileName(base: base, in: folder))
    }

    /// Finishes the recordings that a crash left in `folder`. For the app to call at launch.
    ///
    /// Safe to call while a recording is running in this process, even into the same folder: a
    /// recording holds its partial file, and recovery leaves held files alone. It removes only what is
    /// empty and made by a recording, and leaves everything else where it is.
    static func recoverUnfinished(in folder: URL) async -> RecoveryReport {
        await ScreenRecorderFinisher.recover(in: folder)
    }

    // MARK: Start

    /// Starts recording. When it throws nothing is left running and no file is kept. That includes
    /// `.cancelled`, which is what it throws when `stop()` was called while it was still starting: a
    /// start never succeeds after a stop was asked for.
    func start() async throws(ScreenRecordingFailure) {
        let attempt = try begin()
        do {
            try await launch(attempt: attempt)
        } catch {
            locked { lifecycle.startDidNotSucceed() }
            throw error
        }
    }

    private func begin() throws(ScreenRecordingFailure) -> Int {
        lock.lock()
        defer { lock.unlock() }
        // One recording per recorder: after `stop()` the next one needs a new `ScreenRecorder`.
        guard let attempt = lifecycle.begin() else { throw .alreadyRecording }
        return attempt
    }

    /// Asked after every step of the start that waits, because that is where a stop can arrive: the
    /// start ends here, and what it made so far is given back by whoever notices.
    private func continueStart() throws(ScreenRecordingFailure) {
        guard locked({ lifecycle.shouldContinueStart }) else { throw .cancelled }
    }

    private func launch(attempt: Int) async throws(ScreenRecordingFailure) {
        try await requireScreenRecording()
        try continueStart()

        let directory = destination.deletingLastPathComponent()
        try prepareDestination(directory: directory)

        let content = try await shareableContent()
        try continueStart()
        let capture = try Self.resolve(target: target, options: options, content: content)
        let microphone = await microphoneAllowance()
        try continueStart()
        locked { microphoneWasAllowed = microphone }

        let size = RecordingPixelRule.size(points: capture.points, scale: capture.scale, detail: options.detail)
        let bitrate = tuning.bitsPerSecond
            ?? RecordingBitrateRule.bitsPerSecond(size: size, framesPerSecond: options.framesPerSecond, codec: options.codec)
        let wantsAudio = options.capturesSystemAudio || (options.capturesMicrophone && microphone)

        // From here on there is a partial file, and every way out gives it back. The name is one
        // that nothing else holds: a file already at the destination is never replaced.
        let names = LivePartials.shared.reserve(destination: destination)
        let partial = names.partial
        let writer: ScreenRecorderWriter
        do {
            writer = try ScreenRecorderWriter(
                url: partial, size: size, framesPerSecond: options.framesPerSecond, codec: options.codec,
                bitsPerSecond: bitrate, keyframeSeconds: tuning.keyframeSeconds,
                keyframeFrames: tuning.keyframeFrames ?? RecordingKeyframeRule.maximumFrames(framesPerSecond: options.framesPerSecond),
                withAudio: wantsAudio
            )
        } catch {
            Log.recording.error("the file could not be started: \(Log.describe(error), privacy: .public)")
            // The name was free when it was reserved, so whatever is there now is what the writer made.
            try? FileManager.default.removeItem(at: partial)
            LivePartials.shared.release(partial)
            throw .destinationNotWritable
        }

        let pipeline = ScreenRecorderPipeline(
            writer: writer, target: target, framesPerSecond: options.framesPerSecond, partialURL: partial,
            diskReserve: tuning.diskReserve,
            microphone: ScreenRecorderPipeline.MicrophoneHandling(
                isExpected: options.capturesMicrophone && microphone, levels: tuning.levelsMicrophone,
                dropsAfter: tuning.dropsMicrophoneAfter
            ),
            onEnded: { [weak self] reason in self?.endedByItself(reason, attempt: attempt) },
            onWindowSize: { [windowFit] size in windowFit.reported(size) }
        )
        let configuration = makeConfiguration(capture: capture, size: size, microphone: microphone)
        let stream = SCStream(filter: capture.filter, configuration: configuration, delegate: pipeline)
        var failure: ScreenRecordingFailure?
        var isCapturing = false
        var pausedBeforeCapture = false
        do {
            try stream.addStreamOutput(pipeline, type: .screen, sampleHandlerQueue: pipeline.queue)
            if configuration.capturesAudio {
                try stream.addStreamOutput(pipeline, type: .audio, sampleHandlerQueue: pipeline.queue)
            }
            if configuration.captureMicrophone {
                try stream.addStreamOutput(pipeline, type: .microphone, sampleHandlerQueue: pipeline.queue)
            }
            if let delay = tuning.startDelay { try? await Task.sleep(for: delay) }
            // A pause asked for so far is in force before the first picture can arrive, so that none of
            // what the person paused for is written. One asked for after this point is applied below,
            // as soon as the start has finished.
            pausedBeforeCapture = locked { lifecycle.isPausePending }
            if pausedBeforeCapture { pipeline.pause { [weak self] time in self?.notePause(at: time) } }
            if locked({ lifecycle.shouldContinueStart }) {
                try await stream.startCapture()
                isCapturing = true
            }
        } catch {
            failure = Self.failure(from: error)
        }

        let resolved = Resolved(
            size: size, points: capture.points, scale: capture.scale, framesPerSecond: options.framesPerSecond,
            bitsPerSecond: bitrate, summary: capture.summary
        )
        // The last step, and the one place a start turns into a recording: it is decided together
        // with whether a stop has been asked for, under one lock, so one cannot slip between the two.
        var outcome = RecordingLifecycle.StartOutcome.cancelled
        if failure == nil {
            outcome = locked {
                let outcome = lifecycle.startSucceeded()
                if outcome != .cancelled {
                    self.stream = stream
                    self.pipeline = pipeline
                    self.writer = writer
                    partialURL = partial
                    finalURL = names.final
                    startDate = Date()
                    startHost = ScreenRecorderPipeline.hostSeconds()
                    resolvedTarget = resolved
                    // Begun before anything can end the recording, and ended by `finished()` on
                    // every way out of it.
                    activity = RecordingActivity(reason: "Recording the screen")
                    // A pause asked for during the start is queued here, under the same lock, so a
                    // resume that comes right after reaches the queue behind it.
                    if lifecycle.isPaused { pipeline.pause { [weak self] time in self?.notePause(at: time) } }
                    // Paused before capture began, and resumed since: the pipeline must not stay paused.
                    if pausedBeforeCapture, !lifecycle.isPaused { pipeline.resume { [weak self] time in self?.noteResume(at: time) } }
                }
                if case .recordingThenEnd(let reason) = outcome { startFinishingLocked(reason: reason) }
                return outcome
            }
        }
        guard outcome != .cancelled else {
            await tearDown(stream: isCapturing ? stream : nil, pipeline: pipeline, writer: writer, partial: partial)
            let wasStopped = locked { lifecycle.isStopRequested }
            let error: ScreenRecordingFailure = wasStopped ? .cancelled : (failure ?? .cancelled)
            throw error
        }

        pipeline.startTimer()
        startWatchingTheScreen()
        if case .window = target {
            windowFit.begin(.init(stream: stream, configuration: configuration, canvas: size, window: capture.points))
        }
        Log.recording.info("recording started (\(size.width, privacy: .public) x \(size.height, privacy: .public), \(self.options.framesPerSecond, privacy: .public) fps)")
    }

    /// Starts hearing about the display sleeping and the Mac locking, for the notice that the screen
    /// was dark. A recording that already ended (it ended during the start) has nothing to watch.
    private func startWatchingTheScreen() {
        let watch = ScreenRecorderScreenWatch()
        let isOver = locked {
            guard lifecycle.phase == .recording else { return true }
            screenWatch = watch
            return false
        }
        guard !isOver else { return }
        watch.start { [weak self] event, time in self?.noteScreenEvent(event, at: time) }
    }

    /// What the screen watch tells the recorder, and what a developer command may tell it instead:
    /// a Mac cannot be locked or put to sleep from a script while someone is using it.
    func noteScreenEvent(_ event: ScreenDarkness.Event, at time: TimeInterval = ScreenRecorderPipeline.hostSeconds()) {
        locked { darkness.note(event, at: time) }
    }

    /// Gives back what a start made, newest first, and keeps no file.
    private func tearDown(stream: SCStream?, pipeline: ScreenRecorderPipeline, writer: ScreenRecorderWriter, partial: URL) async {
        if let stream {
            _ = await TimeLimit.run(within: ScreenRecordingLimits.captureStop) { () -> Bool in
                try? await stream.stopCapture()
                return true
            }
        }
        _ = await pipeline.prepareToFinish(endingAt: ScreenRecorderPipeline.hostSeconds())
        writer.cancel()
        try? FileManager.default.removeItem(at: partial)
        LivePartials.shared.release(partial)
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

    /// The folder exists (it is made when it does not, as the first recording into a new folder
    /// needs), can be written, and has the room to start.
    private func prepareDestination(directory: URL) throws(ScreenRecordingFailure) {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { throw .destinationNotWritable }
        } else {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw .destinationNotWritable
            }
        }
        guard FileManager.default.isWritableFile(atPath: directory.path) else { throw .destinationNotWritable }
        // The space a recording can use, purgeable space included, which is what Finder shows.
        if let available = RecordingDiskGuard.availability(at: directory).usable, !RecordingDiskGuard.canStart(availableBytes: available) {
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

    /// Stops the recording and returns when the file is final, or says that it could not be finished
    /// in time and will be at the next launch. Safe to call again: it returns the same result.
    ///
    /// Called while `start()` is still waiting, it stops the start (which throws `.cancelled`) and
    /// returns a result with no file once the start has given everything back, or after
    /// `ScreenRecordingLimits.startAbort` if it has not: the start gives up when it wakes either way,
    /// so a recording is never left running that this call has reported as stopped.
    func stop() async -> ScreenRecordingResult {
        await beginStop().value
    }

    private func beginStop() -> Task<ScreenRecordingResult, Never> {
        lock.lock()
        defer { lock.unlock() }
        // What the ended handler would have been given, this call takes.
        _ = lifecycle.claimResult()
        let task: Task<ScreenRecordingResult, Never>
        switch lifecycle.requestStop() {
        case .joinFinishing:
            return finishTask ?? Task { [self] in nothingRecorded(reason: .stoppedByPerson) }
        case .nothingToFinish:
            task = Task { [self] in nothingRecorded(reason: .stoppedByPerson) }
        case .cancelStart:
            task = Task { [self] in await resultOfCancelledStart() }
        case .finishRecording:
            task = Task { [self] in await finish(reason: .stoppedByPerson) }
        }
        finishTask = task
        return task
    }

    /// The capture ended by itself. Whichever of this and `stop()` comes first decides why it ended.
    private func endedByItself(_ reason: ScreenRecordingEndReason, attempt: Int) {
        lock.lock()
        defer { lock.unlock() }
        if lifecycle.requestEnd(reason, attempt: attempt) { startFinishingLocked(reason: reason) }
    }

    /// Finishes a recording that ended by itself, and hands the result to the owner's handler unless
    /// `stop()` has taken it. Called with the lock held, after the lifecycle said to finish.
    private func startFinishingLocked(reason: ScreenRecordingEndReason) {
        let task = Task { [self] in await finish(reason: reason) }
        finishTask = task
        // Said before the file is made, which is the part that takes the time.
        if let ending = endingHandler { Task { await ending() } }
        Task { [weak self] in
            let result = await task.value
            guard let self else { return }
            let handler = locked { lifecycle.claimResult() ? endHandler : nil }
            guard let handler else { return }
            await handler(result)
        }
    }

    /// A stop that arrived during the start. It waits for the start to notice and give everything
    /// back, so that "stopped" means nothing is running; it does not wait for ever, because a start
    /// waiting on a permission prompt can take as long as the person does.
    private func resultOfCancelledStart() async -> ScreenRecordingResult {
        let deadline = ContinuousClock.now.advanced(by: ScreenRecordingLimits.startAbort)
        while locked({ lifecycle.phase == .starting }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        // Past the deadline the recorder is finished, and the start finds that out when it wakes.
        locked { _ = lifecycle.abandonStart() }
        return nothingRecorded(reason: .stoppedByPerson)
    }

    private func nothingRecorded(reason: ScreenRecordingEndReason) -> ScreenRecordingResult {
        ScreenRecordingResult(
            file: nil, duration: 0, bytes: 0, size: resolved?.size ?? RecordingPixelSize(width: 0, height: 0),
            systemAudio: .notRequested, microphone: .notRequested, reason: reason, target: target
        )
    }

    private func finish(reason: ScreenRecordingEndReason) async -> ScreenRecordingResult {
        // The moment the recording was asked to stop is where it ends.
        let end = ScreenRecorderPipeline.hostSeconds()
        let (stream, pipeline, writer, partial, final) = locked { (self.stream, self.pipeline, self.writer, self.partialURL, self.finalURL) }
        guard let pipeline, let writer, let partial, let final else {
            finished()
            return nothingRecorded(reason: reason)
        }

        // Stopping a stream that already stopped itself is an error and a no-op. If it hangs, going on
        // is safe: the pipeline stops accepting buffers below, so nothing it delivers is written.
        if let stream {
            let stopped = await TimeLimit.run(within: ScreenRecordingLimits.captureStop) { () -> Bool in
                try? await stream.stopCapture()
                return true
            }
            if stopped == nil { Log.recording.error("the capture did not stop in time; going on without it") }
        }
        let prepared = await pipeline.prepareToFinish(endingAt: end)
        let closed = await TimeLimit.run(within: tuning.writerFinishLimit) { () -> WriterEnd in
            if let error = await writer.finish(endingAt: prepared.endTime) { return .failed(error) }
            return .closed
        }
        var statistics = prepared.statistics
        // How long the screen was dark, in the part of the recording that is in the file.
        let (watch, dark) = locked { () -> (ScreenRecorderScreenWatch?, ScreenDarkness) in
            endHost = end
            return (screenWatch, darkness)
        }
        watch?.stop()
        let fit = windowFit.end()
        statistics.windowSizeChanges = fit.changes
        statistics.windowFitFailures = fit.failures
        statistics.screenDarkSeconds = dark.darkSeconds(
            since: statistics.originHostSeconds ?? end, until: end, excluding: prepared.pauses
        )

        let size = resolved?.size ?? RecordingPixelSize(width: 0, height: 0)
        let system = RecordedAudio.outcome(requested: options.capturesSystemAudio, allowed: true, counters: statistics.systemAudioCounters)
        let microphone = RecordedAudio.outcome(
            requested: options.capturesMicrophone, allowed: locked { microphoneWasAllowed }, counters: statistics.microphoneCounters
        )
        var result = ScreenRecordingResult(
            file: nil, duration: 0, bytes: 0, size: size, systemAudio: system, microphone: microphone,
            reason: reason, statistics: statistics, target: target
        )

        guard let closed else {
            // The partial file stays where it is, and stays held: the writer may still be closing it. It is
            // a fragmented movie, so what reached the disk is finished at the next launch.
            Log.recording.error("the file did not close in time; it is left for the next launch to finish")
            result.isLeftForRecovery = true
            finished()
            return result
        }
        if statistics.framesWritten > 0 || FileManager.default.fileExists(atPath: partial.path) {
            await publish(partial: partial, final: final, into: &result, writeError: closed.error)
        }
        LivePartials.shared.release(partial)
        finished()
        Log.recording.info("recording finished (\(result.statistics.framesWritten, privacy: .public) pictures, \(result.file == nil ? "no file" : "saved", privacy: .public))")
        return result
    }

    private enum WriterEnd: Sendable {
        case closed
        case failed(any Error)

        var error: (any Error)? {
            if case .failed(let error) = self { error } else { nil }
        }
    }

    private func finished() {
        locked {
            finishedOrigin = pipeline?.originHostSeconds ?? finishedOrigin
            activity?.end()
            activity = nil
            screenWatch?.stop()
            screenWatch = nil
            stream = nil
            pipeline = nil
            writer = nil
            conversionProgress = nil
            lifecycle.finishCompleted()
        }
    }

    /// Makes the final file out of the partial movie. Whatever happens the recording is kept: if the
    /// conversion fails the movie itself is the result, and if even moving the movie fails, the
    /// partial file is, because it is what exists. What the file holds decides whether it is handed
    /// over as a recording at all.
    private func publish(partial: URL, final: URL, into result: inout ScreenRecordingResult, writeError: Error?) async {
        do {
            try await ScreenRecorderFinisher.makeMP4(from: partial, to: final) { [weak self] fraction in
                self?.setConversionProgress(fraction)
            }
            try? FileManager.default.removeItem(at: partial)
            result.file = final
        } catch {
            Log.recording.error("the MP4 could not be made: \(Log.describe(error), privacy: .public)")
            let movie = final.deletingPathExtension().appendingPathExtension("mov")
            result.file = (try? FileManager.default.moveItem(at: partial, to: movie)) != nil ? movie : partial
            result.isMovieInsteadOfMP4 = true
        }
        if let file = result.file {
            let duration = try? await AVURLAsset(url: file).load(.duration).seconds
            switch RecordedFileVerdict.judge(framesWritten: result.statistics.framesWritten, duration: duration) {
            case .discard:
                try? FileManager.default.removeItem(at: file)
                result.file = nil
                result.isMovieInsteadOfMP4 = false
            case .keepWithoutPicture:
                result.hasNoPicture = true
            case .keep:
                break
            }
            result.duration = duration ?? 0
        }
        if let file = result.file {
            result.bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)??.int64Value ?? 0
        } else {
            result.duration = 0
        }
        if let writeError {
            Log.recording.error("the writer reported: \(Log.describe(writeError), privacy: .public)")
        }
    }

    private func setConversionProgress(_ fraction: Double) {
        locked { conversionProgress = fraction }
    }

    private func locked<Value>(_ body: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
