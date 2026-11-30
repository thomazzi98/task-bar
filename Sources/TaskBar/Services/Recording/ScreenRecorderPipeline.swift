@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import TaskBarCore

/// Everything between ScreenCaptureKit's callbacks and the file, on one serial queue.
///
/// Video, the Mac's audio and the microphone all arrive on `queue`, and so do the timer that
/// drains the mixer and everything that touches the writer, which is why nothing in here needs a
/// lock. Like the meeting's capture classes this is not actor-isolated and builds its closures
/// itself: ScreenCaptureKit calls it from its own threads, and a closure formed inside an isolated
/// context traps there.
@available(macOS 15.0, *)
final class ScreenRecorderPipeline: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// The mixed track is written this far behind the clock, so a buffer that is a little late
    /// still lands in time. The longest delivery delay measured is in the recording's statistics.
    static let mixLatency: TimeInterval = 0.5
    /// The track advances this often, whether or not any audio arrived.
    static let tickInterval: TimeInterval = 0.25
    /// A disk check every this many ticks: ten seconds.
    private static let ticksPerDiskCheck = 40
    /// A look at whether the window or display is still there every this many ticks: two seconds.
    private static let ticksPerTargetCheck = 8
    /// Audio that arrives before the first picture waits for it, up to this long.
    private static let prerollLimit: TimeInterval = 5
    /// With no picture after this long, the track starts at the audio instead.
    private static let pictureGracePeriod: TimeInterval = 2

    /// What the pipeline does with the microphone, from what the recording asked for.
    struct MicrophoneHandling: Sendable {
        /// The microphone is part of this recording, so a stretch with nothing from it is a gap.
        var isExpected = false
        /// Raises it while the Mac is quiet (`MicrophoneLeveler`).
        var levels = true
        /// For the developer commands: what arrives this many seconds after the pipeline starts is
        /// thrown away, as if the microphone had died, to see the gap noticed and told.
        var dropsAfter: TimeInterval?
    }

    let queue = DispatchQueue(label: "io.github.thomazzi98.taskbar.recording", qos: .userInitiated)

    private let writer: ScreenRecorderWriter
    private let target: CaptureTarget
    private let framesPerSecond: Int
    private let partialURL: URL
    private let diskReserve: Int64
    private let microphone: MicrophoneHandling
    private let onEnded: @Sendable (ScreenRecordingEndReason) -> Void

    /// The first picture's time, for whoever asks from outside the queue.
    private let originLock = NSLock()
    private var publishedOrigin: TimeInterval?

    // Everything below is touched on `queue` only.
    private var origin: CMTime?
    private var mixer: AudioMixer?
    private var microphoneWatch: MicrophoneGapWatch?
    private var startedAt: TimeInterval?
    private var preroll: [(samples: [Float], source: AudioMixer.Source, time: TimeInterval)] = []
    private let systemConverter = MixFormatConverter()
    private let microphoneConverter = MixFormatConverter()
    private var pendingAudio: [CMSampleBuffer] = []
    private var lastVideoTime: CMTime?
    /// Kept to hold the last picture until the recording ends.
    private var lastVideoBuffer: CMSampleBuffer?
    private var statistics = ScreenRecordingStatistics()
    private var timer: DispatchSourceTimer?
    private var ticks = 0
    private var isStopped = false
    private var didSignalEnd = false

    init(
        writer: ScreenRecorderWriter, target: CaptureTarget, framesPerSecond: Int, partialURL: URL, diskReserve: Int64,
        microphone: MicrophoneHandling, onEnded: @escaping @Sendable (ScreenRecordingEndReason) -> Void
    ) {
        self.writer = writer
        self.target = target
        self.framesPerSecond = framesPerSecond
        self.partialURL = partialURL
        self.diskReserve = diskReserve
        self.microphone = microphone
        self.onEnded = onEnded
    }

    static func hostSeconds() -> TimeInterval {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    /// When the first picture was captured, in seconds on the host clock: where the file's timeline
    /// begins. Nil until it arrives.
    var originHostSeconds: TimeInterval? {
        originLock.lock()
        defer { originLock.unlock() }
        return publishedOrigin
    }

    // MARK: Running

    func startTimer() {
        queue.async { [self] in
            guard !isStopped, timer == nil else { return }
            let now = Self.hostSeconds()
            startedAt = now
            if microphone.isExpected, writer.hasAudio { microphoneWatch = MicrophoneGapWatch(startingAt: now) }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval, leeway: .milliseconds(50))
            timer.setEventHandler { [self] in tick() }
            self.timer = timer
            timer.resume()
        }
    }

    /// Stops accepting buffers, writes out the last of the audio and says how the file should end.
    /// The stream is stopped before this is called, so nothing arrives after it. `end` is when the
    /// recording was asked to stop, on the capture clock: stopping the stream takes a moment, and
    /// that moment is not part of what the person recorded.
    func prepareToFinish(endingAt end: TimeInterval) async -> PreparedFinish {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: finishOnQueue(end: end)) }
        }
    }

    struct PreparedFinish: Sendable {
        /// Where the session ends: the stop, so a picture that stopped changing holds until then.
        var endTime: CMTime?
        var statistics: ScreenRecordingStatistics
    }

    private func finishOnQueue(end: TimeInterval) -> PreparedFinish {
        isStopped = true
        timer?.cancel()
        timer = nil
        if origin == nil { beginIfAudioIsWaiting(force: true) }
        drainAndWrite(upTo: end)

        // The audio input takes a moment to free up when the encoder is busy; the stream is over
        // and this queue has nothing else to do.
        let deadline = Date().addingTimeInterval(2)
        while !pendingAudio.isEmpty, Date() < deadline {
            flushPendingAudio()
            if !pendingAudio.isEmpty { Thread.sleep(forTimeInterval: 0.01) }
        }

        if let mixer {
            for source in AudioMixer.Source.allCases {
                let counters = mixer.counters[source] ?? AudioMixer.SourceCounters()
                statistics.lateAudioFrames += counters.framesLate
                statistics.audioJumps += counters.jumps
            }
            statistics.systemAudioCounters = mixer.counters[.system] ?? AudioMixer.SourceCounters()
            statistics.microphoneCounters = mixer.counters[.microphone] ?? AudioMixer.SourceCounters()
            statistics.mixedPeak = mixer.mixedPeak
            statistics.mixedSeconds = mixer.duration
            statistics.microphoneLeveler = mixer.leveler?.summary
        }
        statistics.microphoneGapSeconds = microphoneWatch?.gapSeconds ?? 0
        statistics.microphoneFormatChanges = microphoneConverter.formatChanges
        statistics.microphoneSampleRate = microphoneConverter.lastSampleRate
        var endTime: CMTime?
        if origin != nil {
            let frame = 1 / Double(max(framesPerSecond, 1))
            let seconds = max(end, (lastVideoTime?.seconds ?? end) + frame)
            let finish = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            holdLastPicture(until: finish, frameDuration: frame)
            endTime = finish
        }
        lastVideoBuffer = nil
        return PreparedFinish(endTime: endTime, statistics: statistics)
    }

    /// A screen that stopped changing sends no pictures, and the writer ends a track at its last
    /// one, so a recording of a still screen would have a video track shorter than the audio. The
    /// last picture is written once more at the end, which costs the encoder nothing, and the
    /// track is as long as the recording.
    private func holdLastPicture(until end: CMTime, frameDuration: TimeInterval) {
        guard let buffer = lastVideoBuffer, let last = lastVideoTime, writer.canAcceptVideo,
              end.seconds - last.seconds > frameDuration * 1.5
        else { return }
        var timing = CMSampleTimingInfo(
            duration: CMTime(seconds: frameDuration, preferredTimescale: 1_000_000_000),
            presentationTimeStamp: CMTimeSubtract(end, CMTime(seconds: frameDuration, preferredTimescale: 1_000_000_000)),
            decodeTimeStamp: .invalid
        )
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(
            allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy
        ) == noErr, let copy else { return }
        writer.appendVideo(copy)
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isStopped, sampleBuffer.isValid else { return }
        switch type {
        case .screen: handleVideo(sampleBuffer)
        case .audio: handleAudio(sampleBuffer, source: .system)
        case .microphone: handleAudio(sampleBuffer, source: .microphone)
        @unknown default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let bridged = error as NSError
        let reason: ScreenRecordingEndReason = bridged.domain == SCStreamErrorDomain
            ? .fromStreamError(code: bridged.code, message: bridged.localizedDescription, target: target)
            : .captureFailed(bridged.localizedDescription)
        Log.recording.info("the stream ended by itself (\(bridged.domain, privacy: .public) \(bridged.code, privacy: .public))")
        queue.async { [self] in signalEnd(reason) }
    }

    // MARK: Pictures

    private func handleVideo(_ buffer: CMSampleBuffer) {
        // ScreenCaptureKit also sends "idle" and "blank" frames, which carry no picture.
        let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        let raw = attachments?.first?[.status] as? Int
        guard raw == SCFrameStatus.complete.rawValue, CMSampleBufferGetImageBuffer(buffer) != nil else {
            statistics.framesSkipped += 1
            if !statistics.skippedStatuses.contains(raw ?? -1) { statistics.skippedStatuses.append(raw ?? -1) }
            return
        }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer)
        if origin == nil { begin(at: time) }
        if let lastVideoTime, time <= lastVideoTime {
            statistics.framesDropped += 1
            return
        }
        // A busy encoder makes the picture wait; waiting here would stall the capture and the
        // audio behind it, so the picture is dropped instead.
        guard writer.canAcceptVideo else {
            statistics.framesDropped += 1
            return
        }
        if writer.appendVideo(buffer) {
            statistics.framesWritten += 1
            lastVideoTime = time
            lastVideoBuffer = buffer
        } else {
            signalWriteFailure()
        }
    }

    /// The first picture is where the file begins: the track is laid out from its time, and
    /// whatever audio arrived before it is placed now.
    private func begin(at time: CMTime) {
        guard origin == nil else { return }
        origin = time
        statistics.originHostSeconds = time.seconds
        originLock.lock()
        publishedOrigin = time.seconds
        originLock.unlock()
        writer.startSession(at: time)
        guard writer.hasAudio else { return }
        // Only a microphone in this recording is levelled: without one there is no lane to raise.
        mixer = AudioMixer(startTime: time.seconds, leveler: microphone.isExpected && microphone.levels ? MicrophoneLeveler() : nil)
        for item in preroll { mixer?.add(item.samples, from: item.source, at: item.time) }
        preroll = []
    }

    /// A screen that never delivers a picture would hold the audio back forever.
    private func beginIfAudioIsWaiting(force: Bool = false) {
        guard origin == nil, let earliest = preroll.map(\.time).min() else { return }
        guard force || Self.hostSeconds() - earliest > Self.pictureGracePeriod else { return }
        begin(at: CMTime(seconds: earliest, preferredTimescale: 1_000_000_000))
    }

    // MARK: Audio

    private func handleAudio(_ buffer: CMSampleBuffer, source: AudioMixer.Source) {
        guard writer.hasAudio else { return }
        if source == .microphone {
            if let drops = microphone.dropsAfter, let startedAt, Self.hostSeconds() - startedAt > drops { return }
            microphoneWatch?.microphoneArrived(at: Self.hostSeconds())
        }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        let length = MixFormatConverter.seconds(of: buffer)
        statistics.maximumAudioDelay = max(statistics.maximumAudioDelay, Self.hostSeconds() - (time + length))

        let converter = source == .system ? systemConverter : microphoneConverter
        guard let samples = converter.samples(from: buffer) else { return }

        var peak: Float = 0
        for sample in samples where abs(sample) > peak { peak = abs(sample) }
        switch source {
        case .system:
            statistics.systemAudioSeconds += length
            statistics.systemAudioPeak = max(statistics.systemAudioPeak, peak)
        case .microphone:
            statistics.microphoneSeconds += length
            statistics.microphonePeak = max(statistics.microphonePeak, peak)
        }

        if mixer != nil {
            mixer?.add(samples, from: source, at: time)
        } else {
            preroll.append((samples, source, time))
            let limit = Int(Self.prerollLimit * Double(AudioMixer.sampleRate)) * AudioMixer.channelCount
            while preroll.reduce(0, { $0 + $1.samples.count }) > limit, !preroll.isEmpty { preroll.removeFirst() }
        }
    }

    /// The track advances with the clock: silence is written where nothing was heard, so the
    /// audio never has a hole in it and never falls behind the picture.
    private func tick() {
        guard !isStopped else { return }
        ticks += 1
        if origin == nil { beginIfAudioIsWaiting() }
        let now = Self.hostSeconds()
        microphoneWatch?.tick(at: now)
        drainAndWrite(upTo: now - Self.mixLatency)
        if ticks.isMultiple(of: Self.ticksPerTargetCheck) { checkTarget() }
        if ticks.isMultiple(of: Self.ticksPerDiskCheck) { checkDisk() }
    }

    private func drainAndWrite(upTo time: TimeInterval) {
        guard let origin, let before = mixer?.framesWritten, let samples = mixer?.drain(upTo: time), !samples.isEmpty else {
            flushPendingAudio()
            return
        }
        let start = CMTimeAdd(origin, CMTime(value: Int64(before), timescale: CMTimeScale(AudioMixer.sampleRate)))
        if let buffer = MixedAudioBuffers.make(samples: samples, at: start) {
            pendingAudio.append(buffer)
        }
        flushPendingAudio()
    }

    private func flushPendingAudio() {
        while let first = pendingAudio.first, writer.canAcceptAudio {
            guard writer.appendAudio(first) else {
                signalWriteFailure()
                return
            }
            pendingAudio.removeFirst()
        }
    }

    // MARK: Ending

    /// ScreenCaptureKit does not end a stream when its window is closed: on this Mac it sends one
    /// frame with the "suspended" status and then nothing, for as long as the stream runs. So the
    /// window server is asked, which for one window id or the list of displays costs next to nothing.
    private func checkTarget() {
        switch target {
        case .window(let id):
            let windows = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]]
            if windows?.isEmpty == true { signalEnd(.windowClosed) }
        case .display(let id), .region(let id, _):
            var displays = [CGDirectDisplayID](repeating: 0, count: 32)
            var count: UInt32 = 0
            guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return }
            if !displays.prefix(Int(count)).contains(id) { signalEnd(.displayDisconnected) }
        }
    }

    private func checkDisk() {
        let attributes = try? FileManager.default.attributesOfItem(atPath: partialURL.path)
        let recorded = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        // What can really be used, purgeable space included: the plain figure alone would stop a long
        // recording on a nearly full disk while Finder shows room.
        let available = RecordingDiskGuard.availability(at: partialURL.deletingLastPathComponent()).usable
        guard let available else { return }
        if RecordingDiskGuard.mustStop(availableBytes: available, recordedBytes: recorded, reserve: diskReserve) {
            signalEnd(.diskNearlyFull)
        }
    }

    private func signalWriteFailure() {
        let detail = writer.failure?.localizedDescription ?? "The recording file could not be written."
        Log.recording.error("the writer failed")
        signalEnd(.writeFailed(detail))
    }

    /// The recorder is told once, from this queue; what happens next is its business.
    private func signalEnd(_ reason: ScreenRecordingEndReason) {
        guard !didSignalEnd, !isStopped else { return }
        didSignalEnd = true
        onEnded(reason)
    }
}
