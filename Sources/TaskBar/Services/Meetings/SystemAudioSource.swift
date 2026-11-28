@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import TaskBarCore

/// How the aggregate device behind the process tap is put together. Which one works can differ
/// from one Mac to another, so both are kept and the check command can pick.
enum SystemAudioVariant: String, Sendable, CaseIterable {
    /// The tap inside an aggregate device that also names the default output device as its main
    /// sub-device, so the aggregate runs on that device's clock.
    case b
    /// The tap alone. The default: measured on a MacBook whose speakers run at 44.1 kHz, this
    /// aggregate runs at the tap's own 48 kHz, while variant b ran at the device's rate and
    /// disagreed with the format the tap reports.
    case a
}

/// Everything the Mac plays, captured with a Core Audio process tap (macOS 14.2 and later).
///
/// Global and mono, so audio sent to any output device is heard and nothing is lost to a careless
/// downmix, with this process excluded so the app never transcribes itself. The first start asks
/// for permission; there is no way to ask without starting, and a denied tap delivers silence
/// with no error, which is why `--system-audio-check` exists.
///
/// All control calls run on one private queue and the IO block on another, never on a nil queue,
/// which would run Swift on the real-time thread. Like the other capture classes this is
/// nonisolated and builds its closures here.
@available(macOS 14.2, *)
final class SystemAudioSource: AudioSource, @unchecked Sendable {
    /// What the check command prints.
    struct Info: Sendable {
        var tapFormat: String?
        var variant: SystemAudioVariant?
        var outputDevice: String?
        var tapSampleRate: Double?
        /// The aggregate device's own rate: if it differs from the tap's, the tap format is not
        /// what the IO block receives and the rate used for conversion is wrong.
        var aggregateSampleRate: Double?
        var callbackCount = 0
        /// Callbacks that carried no buffer in the tap's layout, so nothing could be read.
        var rejectedCount = 0
        var peak: Float = 0
    }

    private static let debounce: TimeInterval = 0.5
    private static let watchdogInterval: TimeInterval = 3
    private static let restartLimit = 5
    private static let restartWindow: TimeInterval = 10

    private let requestedVariant: SystemAudioVariant
    private let control = DispatchQueue(label: "io.github.thomazzi98.taskbar.tap.control")
    private let ioQueue = DispatchQueue(label: "io.github.thomazzi98.taskbar.tap.io", qos: .userInteractive)
    /// Listener blocks run here, apart from `control`, because removing a listener may wait for
    /// one that is running, and that wait must not be on the queue doing the removing.
    private let listenerQueue = DispatchQueue(label: "io.github.thomazzi98.taskbar.tap.listeners")
    private let counters = Counters()
    private let infoLock = NSLock()
    private var currentInfo = Info()

    // Everything below is touched on `control` only.
    private var pipe: AudioEventPipe?
    private var session: TapSession?
    private var isRunning = false
    private var generation = 0
    private var restartWork: DispatchWorkItem?
    private var watchdogWork: DispatchWorkItem?
    private var restartTimes: [UInt64] = []
    private var watch = SystemAudioWatch()
    private var callbacksAtLastCheck = 0

    init(variant: SystemAudioVariant = .a) {
        requestedVariant = variant
    }

    var info: Info {
        infoLock.lock()
        defer { infoLock.unlock() }
        var info = currentInfo
        (info.callbackCount, info.rejectedCount, info.peak) = counters.snapshot()
        return info
    }

    func start() throws -> AsyncStream<AudioSourceEvent> {
        try control.sync {
            guard !isRunning else { throw AudioCaptureError.alreadyRunning }
            // Ten seconds of buffers of roughly 10 ms.
            let pipe = AudioEventPipe(capacity: 1024, name: "System audio")
            self.pipe = pipe
            isRunning = true
            restartTimes = []
            counters.reset()
            do {
                try startSession()
            } catch {
                isRunning = false
                self.pipe = nil
                pipe.finish()
                throw error
            }
            return pipe.stream
        }
    }

    func stop() {
        control.sync {
            guard isRunning else { return }
            isRunning = false
            generation += 1
            restartWork?.cancel()
            restartWork = nil
            watchdogWork?.cancel()
            watchdogWork = nil
            session?.tearDown()
            session = nil
            pipe?.yield(.finished)
            pipe?.finish()
            pipe = nil
        }
    }

    // MARK: Starting

    /// Builds the tap and starts it with the requested variant; when that fails the half-built
    /// session is torn down and the other variant gets one turn.
    private func startSession() throws {
        guard let pipe else { return }
        let built: TapSession
        do {
            built = try buildSession(variant: requestedVariant)
        } catch {
            Log.meeting.error("system audio variant failed (\(error.localizedDescription, privacy: .public)), trying the other")
            // Whichever variant was asked for, the other one is worth one try.
            built = try buildSession(variant: requestedVariant == .a ? .b : .a)
        }
        session = built

        let format = built.format
        infoLock.lock()
        currentInfo.tapFormat = format.map(AudioBuffers.describe)
        currentInfo.tapSampleRate = format?.sampleRate
        currentInfo.variant = built.variant
        currentInfo.outputDevice = built.outputDeviceName
        currentInfo.aggregateSampleRate = built.aggregateSampleRate
        infoLock.unlock()

        pipe.setName("System audio")
        pipe.yield(.running("System audio"))
        Log.meeting.info("system audio started, variant \(built.variant.rawValue, privacy: .public)")
        watch = SystemAudioWatch()
        callbacksAtLastCheck = counters.snapshot().count
        scheduleWatchdog()
    }

    private func buildSession(variant: SystemAudioVariant) throws -> TapSession {
        let session = TapSession(variant: variant)
        do {
            try session.build(
                control: control,
                ioQueue: ioQueue,
                listenerQueue: listenerQueue,
                pipe: pipe,
                counters: counters,
                onChange: { [weak self] reason in
                    guard let self else { return }
                    control.async { self.deviceChanged(reason) }
                }
            )
        } catch {
            session.tearDown()
            throw error
        }
        return session
    }

    // MARK: Restarting

    private func deviceChanged(_ reason: String) {
        guard isRunning else { return }
        Log.meeting.info("system audio changed: \(reason, privacy: .public)")
        scheduleRestart(after: Self.debounce)
    }

    /// A device switch fires several listeners at once. They become one rebuild.
    private func scheduleRestart(after delay: TimeInterval) {
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restart() }
        restartWork = work
        control.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func restart() {
        guard isRunning else { return }
        watchdogWork?.cancel()
        session?.tearDown()
        session = nil
        generation += 1

        let now = mach_absolute_time()
        let window = HostClock.ticks(forSeconds: Self.restartWindow)
        restartTimes = restartTimes.filter { now &- $0 < window }
        guard restartTimes.count < Self.restartLimit else {
            Log.meeting.error("system audio gave up after \(Self.restartLimit, privacy: .public) restarts")
            pipe?.yield(.failed("The audio output keeps changing, so system audio capture stopped."))
            return
        }
        restartTimes.append(now)

        pipe?.yield(.restarting("System audio"))
        do {
            try startSession()
        } catch {
            Log.meeting.error("system audio restart failed: \(error.localizedDescription, privacy: .public)")
            pipe?.yield(.restarting("System audio: \(error.localizedDescription)"))
            scheduleRestart(after: 1)
        }
    }

    // MARK: Watchdog

    /// Reports `.failed` when another process is playing and no IO callback arrives, and
    /// `.running` again when that ends. No callbacks alone is not a fault: macOS calls a tap back
    /// only while something plays, so a quiet Mac gives none (`SystemAudioWatch` has the rule and
    /// what was measured). A tap whose permission was denied still calls back, with silence, so
    /// this catches a dead device or a broken aggregate, not a missing permission.
    private func scheduleWatchdog() {
        watchdogWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkWatchdog() }
        watchdogWork = work
        control.asyncAfter(deadline: .now() + Self.watchdogInterval, execute: work)
    }

    private func checkWatchdog() {
        guard isRunning, session != nil else { return }
        let count = counters.snapshot().count
        let change = watch.check(
            callbacksArrived: count != callbacksAtLastCheck,
            anotherProcessIsPlaying: AudioDevices.anotherProcessIsPlaying()
        )
        switch change {
        case .stalled:
            Log.meeting.error("system audio: something is playing and no callbacks arrived")
            pipe?.yield(.failed("No audio is arriving from the Mac's output. Check the output device."))
        case .recovered:
            pipe?.yield(.running("System audio"))
        case .none:
            break
        }
        callbacksAtLastCheck = count
        scheduleWatchdog()
    }
}

// MARK: - Counters

@available(macOS 14.2, *)
private final class Counters: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var rejected = 0
    private var peak: Float = 0

    func reset() {
        lock.lock()
        (count, rejected, peak) = (0, 0, 0)
        lock.unlock()
    }

    /// An IO callback whose audio was copied out. Called from the IO block.
    func note(peak newPeak: Float) {
        lock.lock()
        count += 1
        peak = max(peak, newPeak)
        lock.unlock()
    }

    /// An IO callback with no buffer this code could use. It still proves the device is calling.
    func noteRejected() {
        lock.lock()
        count += 1
        rejected += 1
        lock.unlock()
    }

    func snapshot() -> (count: Int, rejected: Int, peak: Float) {
        lock.lock()
        defer { lock.unlock() }
        return (count, rejected, peak)
    }
}

// MARK: - One tap

/// The Core Audio objects behind one running tap, built step by step and torn down in the
/// reverse order. Used on the control queue only.
@available(macOS 14.2, *)
private final class TapSession {
    let variant: SystemAudioVariant
    private(set) var format: AVAudioFormat?
    private(set) var outputDeviceName: String?
    private(set) var aggregateSampleRate: Double?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var isStarted = false
    private var listeners: [Listener] = []
    private var listenerQueue: DispatchQueue?

    private struct Listener {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    init(variant: SystemAudioVariant) {
        self.variant = variant
    }

    /// The sequence from the plan: translate our pid, create the tap, read its format, create the
    /// aggregate device, listen for changes, install the IO block, start.
    func build(
        control: DispatchQueue,
        ioQueue: DispatchQueue,
        listenerQueue: DispatchQueue,
        pipe: AudioEventPipe?,
        counters: Counters,
        onChange: @escaping @Sendable (String) -> Void
    ) throws {
        let system = AudioObjectID(kAudioObjectSystemObject)

        // 1. Our own audio object, so the tap can leave it out. Unknown is not an error: a process
        //    that has never touched audio has no object yet, and then there is nothing to exclude.
        let ownObject = try Self.audioObject(forProcess: getpid())

        // 2. A global, mono tap. Unmuted: the user must keep hearing the meeting.
        let excluded = ownObject == AudioObjectID(kAudioObjectUnknown) ? [] : [ownObject]
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: excluded)
        let tapUUID = UUID()
        description.name = "TaskBar Meeting Tap"
        description.uuid = tapUUID
        description.isPrivate = true
        description.muteBehavior = .unmuted

        // 3.
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw AudioCaptureError.coreAudio(call: "AudioHardwareCreateProcessTap", status: status) }

        // 4. Never assume the rate: speakers commonly run at 44.1 kHz and the microphone at 48.
        var streamDescription = AudioStreamBasicDescription()
        try CoreAudioProperty.read(tapID, kAudioTapPropertyFormat, into: &streamDescription, call: "kAudioTapPropertyFormat")
        guard streamDescription.mSampleRate > 0, streamDescription.mChannelsPerFrame > 0,
              let tapFormat = AVAudioFormat(streamDescription: &streamDescription)
        else {
            throw AudioCaptureError.invalidFormat("The audio tap reports an unusable format (\(streamDescription.mSampleRate) Hz).")
        }
        format = tapFormat

        // 5. A private aggregate device that carries the tap.
        var composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "TaskBar Meeting Tap",
            kAudioAggregateDeviceUIDKey: "io.github.thomazzi98.taskbar.tap.\(tapUUID.uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]
        if variant == .b {
            guard let output = AudioDevices.defaultDevice(input: false) else {
                throw AudioCaptureError.noDevice("There is no default audio output device.")
            }
            let outputUID = try AudioDevices.uid(of: output)
            outputDeviceName = AudioDevices.name(of: output)
            composition[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
            composition[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputUID]]
        } else {
            outputDeviceName = AudioDevices.defaultDevice(input: false).flatMap(AudioDevices.name(of:))
        }
        status = AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregateID)
        guard status == noErr else { throw AudioCaptureError.coreAudio(call: "AudioHardwareCreateAggregateDevice", status: status) }
        aggregateSampleRate = AudioDevices.nominalSampleRate(of: aggregateID)

        // 8. Anything that changes the output, or restarts the audio service, invalidates the
        //    aggregate. Added before the device starts so no change slips through.
        self.listenerQueue = listenerQueue
        addListener(system, kAudioHardwarePropertyDefaultOutputDevice, reason: "default output device", onChange: onChange)
        addListener(system, kAudioHardwarePropertyServiceRestarted, reason: "audio service restarted", onChange: onChange)
        addListener(aggregateID, kAudioDevicePropertyDeviceIsAlive, reason: "aggregate device died", onChange: onChange)

        // 6. The IO block copies, because the buffer list is only valid during the call.
        let ioBlock: AudioDeviceIOBlock = { _, inputData, inputTime, _, _ in
            guard let buffer = AudioBuffers.copyTapInput(inputData, format: tapFormat) else {
                counters.noteRejected()
                return
            }
            counters.note(peak: AudioBuffers.peak(of: buffer))
            pipe?.yield(AudioChunk(buffer: buffer, hostTime: inputTime.pointee.mHostTime))
        }
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue, ioBlock)
        guard status == noErr, procID != nil else {
            throw AudioCaptureError.coreAudio(call: "AudioDeviceCreateIOProcIDWithBlock", status: status)
        }

        // 7. The permission prompt appears here on first use.
        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else { throw AudioCaptureError.coreAudio(call: "AudioDeviceStart", status: status) }
        isStarted = true
    }

    /// Stop, destroy the IO proc, remove the listeners, destroy the aggregate, destroy the tap.
    /// Safe on a half-built session and safe to call twice.
    func tearDown() {
        if isStarted || procID != nil {
            if isStarted { Self.log(AudioDeviceStop(aggregateID, procID), "AudioDeviceStop") }
            if let procID { Self.log(AudioDeviceDestroyIOProcID(aggregateID, procID), "AudioDeviceDestroyIOProcID") }
        }
        isStarted = false
        procID = nil

        if let listenerQueue {
            for var listener in listeners {
                Self.log(
                    AudioObjectRemovePropertyListenerBlock(listener.object, &listener.address, listenerQueue, listener.block),
                    "AudioObjectRemovePropertyListenerBlock"
                )
            }
        }
        listeners = []

        if aggregateID != AudioObjectID(kAudioObjectUnknown) {
            Self.log(AudioHardwareDestroyAggregateDevice(aggregateID), "AudioHardwareDestroyAggregateDevice")
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            Self.log(AudioHardwareDestroyProcessTap(tapID), "AudioHardwareDestroyProcessTap")
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    // MARK: Helpers

    private func addListener(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        reason: String,
        onChange: @escaping @Sendable (String) -> Void
    ) {
        guard let listenerQueue else { return }
        var address = CoreAudioProperty.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange(reason) }
        let status = AudioObjectAddPropertyListenerBlock(object, &address, listenerQueue, block)
        if status == noErr {
            listeners.append(Listener(object: object, address: address, block: block))
        } else {
            // The tap still works; it just will not rebuild itself for this change.
            Log.meeting.error("adding the \(reason, privacy: .public) listener failed (\(AudioCaptureError.describe(status), privacy: .public))")
        }
    }

    private static func audioObject(forProcess pid: pid_t) throws -> AudioObjectID {
        var address = CoreAudioProperty.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var qualifier = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &qualifier, &size, &object
        )
        guard status == noErr else {
            throw AudioCaptureError.coreAudio(call: "kAudioHardwarePropertyTranslatePIDToProcessObject", status: status)
        }
        return object
    }

    private static func log(_ status: OSStatus, _ call: String) {
        guard status != noErr else { return }
        Log.meeting.error("\(call, privacy: .public) failed (\(AudioCaptureError.describe(status), privacy: .public))")
    }
}
