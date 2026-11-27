@preconcurrency import AVFoundation
import Foundation

/// The default microphone as an `AudioSource`.
///
/// Not actor-isolated, and every closure it hands to the system is formed in this nonisolated
/// class: the tap block runs on an audio thread and the configuration-change notification on
/// whichever thread posted it, and a closure formed in an isolated context traps there.
final class MicrophoneSource: AudioSource, @unchecked Sendable {
    /// What the check commands print.
    struct Info: Sendable {
        var deviceName: String?
        var format: String?
    }

    private static let debounce: TimeInterval = 0.5
    private static let restartLimit = 5
    private static let restartWindow: TimeInterval = 10

    private let queue = DispatchQueue(label: "io.github.thomazzi98.taskbar.microphone")
    private let infoLock = NSLock()
    private var currentInfo = Info()

    // Everything below is touched on `queue` only.
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var pipe: AudioEventPipe?
    private var isRunning = false
    private var generation = 0
    private var restartWork: DispatchWorkItem?
    private var restartTimes: [UInt64] = []

    var info: Info {
        infoLock.lock()
        defer { infoLock.unlock() }
        return currentInfo
    }

    func start() throws -> AsyncStream<AudioSourceEvent> {
        try queue.sync {
            guard !isRunning else { throw AudioCaptureError.alreadyRunning }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .denied, .restricted:
                throw DictationError.microphoneDenied
            default:
                break
            }

            // Ten seconds of 4096-frame buffers at 48 kHz.
            let pipe = AudioEventPipe(capacity: 128, name: "Microphone")
            self.pipe = pipe
            isRunning = true
            restartTimes = []
            do {
                try startEngine()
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
        queue.sync {
            guard isRunning else { return }
            isRunning = false
            generation += 1
            restartWork?.cancel()
            restartWork = nil
            tearDownEngine()
            pipe?.yield(.finished)
            pipe?.finish()
            pipe = nil
        }
    }

    // MARK: Engine

    /// A fresh engine every time. A restarted engine keeps its old input format, and installing a
    /// tap with a format that no longer matches the device raises an Objective-C exception that
    /// Swift cannot catch.
    private func startEngine() throws {
        guard let pipe else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioCaptureError.invalidFormat(
                "The microphone reports no audio format (sample rate \(Int(format.sampleRate)), \(format.channelCount) channels). Is an input device connected?"
            )
        }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
            // The engine reuses `buffer` as soon as this block returns.
            guard let copy = AudioBuffers.copy(buffer) else { return }
            let hostTime = time.isHostTimeValid ? time.hostTime : mach_absolute_time()
            pipe.yield(AudioChunk(buffer: copy, hostTime: hostTime))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw AudioCaptureError.engine("Could not start the microphone: \(error.localizedDescription)")
        }

        let generation = generation
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // Never rebuild in here: the SDK header warns that doing so can deadlock.
            guard let self else { return }
            queue.async { self.configurationChanged(generation: generation) }
        }
        self.engine = engine

        let device = AudioDevices.defaultDevice(input: true).flatMap(AudioDevices.name(of:)) ?? "Microphone"
        infoLock.lock()
        currentInfo = Info(deviceName: device, format: AudioBuffers.describe(format))
        infoLock.unlock()
        pipe.setName(device)
        pipe.yield(.running(device))
        Log.meeting.info("microphone started (\(AudioBuffers.describe(format), privacy: .public))")
    }

    private func tearDownEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning { engine.stop() }
        }
        engine = nil
    }

    // MARK: Restarting

    private func configurationChanged(generation: Int) {
        guard isRunning, generation == self.generation else { return }
        scheduleRestart(after: Self.debounce)
    }

    /// A burst of notifications (a Bluetooth headset connecting sends several) becomes one restart.
    private func scheduleRestart(after delay: TimeInterval) {
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restart() }
        restartWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func restart() {
        guard isRunning else { return }
        tearDownEngine()
        generation += 1

        let now = mach_absolute_time()
        let window = HostClock.ticks(forSeconds: Self.restartWindow)
        restartTimes = restartTimes.filter { now &- $0 < window }
        guard restartTimes.count < Self.restartLimit else {
            Log.meeting.error("microphone gave up after \(Self.restartLimit, privacy: .public) restarts")
            pipe?.yield(.failed("The microphone keeps reconfiguring, so capture stopped. Check the input device."))
            return
        }
        restartTimes.append(now)

        pipe?.yield(.restarting("Microphone"))
        Log.meeting.info("microphone restarting (\(self.restartTimes.count, privacy: .public) in the window)")
        do {
            try startEngine()
        } catch {
            Log.meeting.error("microphone restart failed: \(error.localizedDescription, privacy: .public)")
            pipe?.yield(.restarting("Microphone: \(error.localizedDescription)"))
            // Counts against the limit above, so a device that never comes back ends in `.failed`.
            scheduleRestart(after: 1)
        }
    }
}
