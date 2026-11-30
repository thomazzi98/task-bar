import Foundation

/// The choices of Settings > Screen recording that shape a recording, read from what is stored.
///
/// Stored values are read leniently, like the app's other settings: one this version does not know
/// falls back to the default instead of failing, so a settings file written by another version, or
/// by hand, never stops a recording.
public struct ScreenRecordingPreferences: Equatable, Sendable {
    public var codec: ScreenRecordingOptions.Codec
    public var detail: ScreenRecordingOptions.Detail
    public var framesPerSecond: Int
    public var showsCursor: Bool
    /// The popover and the meeting panel are left out of a display or region recording unless this is on.
    public var includesOwnWindows: Bool
    /// Finder shows the file when a recording made on its own ends.
    public var revealsInFinder: Bool

    /// The frame rates Settings offers: 15 for slides and calls, 30 for most things, 60 for motion.
    public static let frameRates = [15, 30, 60]
    public static let defaultFrameRate = 30

    public init(
        codec: ScreenRecordingOptions.Codec = .h264,
        detail: ScreenRecordingOptions.Detail = .sharp,
        framesPerSecond: Int = ScreenRecordingPreferences.defaultFrameRate,
        showsCursor: Bool = true,
        includesOwnWindows: Bool = false,
        revealsInFinder: Bool = true
    ) {
        self.codec = codec
        self.detail = detail
        self.framesPerSecond = Self.frameRate(from: framesPerSecond)
        self.showsCursor = showsCursor
        self.includesOwnWindows = includesOwnWindows
        self.revealsInFinder = revealsInFinder
    }

    /// 15, 30 or 60: any other stored number is the default, which is what the recorder is tuned for.
    public static func frameRate(from stored: Int) -> Int {
        frameRates.contains(stored) ? stored : defaultFrameRate
    }

    /// What the recorder is given: these choices, and the two sounds the picker ended with.
    public func options(capturesMicrophone: Bool, capturesSystemAudio: Bool) -> ScreenRecordingOptions {
        ScreenRecordingOptions(
            capturesSystemAudio: capturesSystemAudio,
            capturesMicrophone: capturesMicrophone,
            framesPerSecond: framesPerSecond,
            codec: codec,
            detail: detail,
            showsCursor: showsCursor,
            includesOwnWindows: includesOwnWindows
        )
    }
}

extension CaptureSelection.Memory {
    /// What the picker kept, as the defaults store it. Whatever cannot be read is forgotten, and
    /// the picker opens on its first choice.
    public init(storedData data: Data?) {
        if let data, let decoded = try? JSONDecoder().decode(Self.self, from: data) {
            self = decoded
        } else {
            self = Self()
        }
    }

    public var storedData: Data? { try? JSONEncoder().encode(self) }
}
