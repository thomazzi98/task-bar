import CoreAudio
import Foundation

/// Typed reads of Core Audio properties, which are otherwise `UnsafeMutableRawPointer` plumbing.
enum CoreAudioProperty {
    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Reads a plain value (an integer, a double, a struct) and throws with the call's name on failure.
    static func read<Value>(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        into value: inout Value,
        call: String
    ) throws {
        var address = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, UnsafeMutableRawPointer($0))
        }
        guard status == noErr else { throw AudioCaptureError.coreAudio(call: call, status: status) }
    }

    /// Reads a string property. Core Audio hands over a retained `CFString`.
    static func string(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        call: String
    ) throws -> String {
        var address = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { throw AudioCaptureError.coreAudio(call: call, status: status) }
        return value.takeRetainedValue() as String
    }
}

/// The Mac's default devices, by name, for the status lines and the doctor command.
enum AudioDevices {
    struct Description {
        var name: String
        var sampleRate: Double?
        var transport: String
    }

    static func defaultDevice(input: Bool) -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        let selector = input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        do {
            try CoreAudioProperty.read(
                AudioObjectID(kAudioObjectSystemObject), selector, into: &device, call: "AudioObjectGetPropertyData(default device)"
            )
        } catch {
            return nil
        }
        return device == AudioObjectID(kAudioObjectUnknown) ? nil : device
    }

    /// Whether a process other than this one is running audio output right now.
    ///
    /// A tap is driven only while some process plays (see `SystemAudioWatch`). A device's own
    /// "is running" flag cannot say so: a headset that is also the microphone is running for the
    /// capture itself. The per-process flag is exactly what the tap depends on. When it cannot be
    /// read the answer is no, which errs towards saying nothing.
    @available(macOS 14.2, *)
    static func anotherProcessIsPlaying() -> Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = CoreAudioProperty.address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var processes = [AudioObjectID](
            repeating: AudioObjectID(kAudioObjectUnknown), count: Int(size) / MemoryLayout<AudioObjectID>.size
        )
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return false }
        let own = getpid()
        return processes.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).contains { process in
            var pid: pid_t = -1
            var isRunningOutput: UInt32 = 0
            do {
                try CoreAudioProperty.read(process, kAudioProcessPropertyPID, into: &pid, call: "process pid")
                try CoreAudioProperty.read(
                    process, kAudioProcessPropertyIsRunningOutput, into: &isRunningOutput, call: "process is running output"
                )
            } catch {
                return false
            }
            return pid != own && isRunningOutput != 0
        }
    }

    static func name(of device: AudioObjectID) -> String? {
        try? CoreAudioProperty.string(device, kAudioObjectPropertyName, call: "AudioObjectGetPropertyData(name)")
    }

    static func uid(of device: AudioObjectID) throws -> String {
        try CoreAudioProperty.string(device, kAudioDevicePropertyDeviceUID, call: "AudioObjectGetPropertyData(device UID)")
    }

    static func nominalSampleRate(of device: AudioObjectID) -> Double? {
        var rate: Float64 = 0
        do {
            try CoreAudioProperty.read(device, kAudioDevicePropertyNominalSampleRate, into: &rate, call: "nominal sample rate")
        } catch {
            return nil
        }
        return rate > 0 ? rate : nil
    }

    /// How the device is connected: built-in, USB, Bluetooth, and so on.
    static func transport(of device: AudioObjectID) -> String {
        var code: UInt32 = 0
        do {
            try CoreAudioProperty.read(device, kAudioDevicePropertyTransportType, into: &code, call: "transport type")
        } catch {
            return "unknown"
        }
        switch code {
        case kAudioDeviceTransportTypeBuiltIn: return "built-in"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeVirtual: return "virtual"
        case kAudioDeviceTransportTypeAggregate: return "aggregate"
        default: return AudioCaptureError.describe(OSStatus(bitPattern: code))
        }
    }

    /// The Mac's own loudspeakers are the output, as opposed to headphones, a display, or anything
    /// else: a built-in device whose active data source is the internal speaker. The headphone
    /// jack is the same built-in device with another source. A device that does not say stays
    /// false, so nobody is told off for a guess.
    static func isBuiltInSpeaker(_ device: AudioObjectID) -> Bool {
        var transport: UInt32 = 0
        guard (try? CoreAudioProperty.read(device, kAudioDevicePropertyTransportType, into: &transport, call: "transport type")) != nil,
              transport == kAudioDeviceTransportTypeBuiltIn
        else { return false }
        var source: UInt32 = 0
        guard (try? CoreAudioProperty.read(
            device, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput, into: &source, call: "data source"
        )) != nil else { return false }
        // 'ispk': the internal speaker. ('hdpn' is the headphones.)
        return source == 0x6973_706B
    }

    static func defaultOutputIsBuiltInSpeaker() -> Bool {
        defaultDevice(input: false).map(isBuiltInSpeaker) ?? false
    }

    static func describeDefault(input: Bool) -> Description? {
        guard let device = defaultDevice(input: input) else { return nil }
        return Description(
            name: name(of: device) ?? "unnamed device",
            sampleRate: nominalSampleRate(of: device),
            transport: transport(of: device)
        )
    }
}
