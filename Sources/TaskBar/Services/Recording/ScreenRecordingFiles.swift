@preconcurrency import AVFoundation
import Foundation

/// What can be read of a finished recording without playing it.
enum ScreenRecordingFiles {
    /// The length of the file in seconds, or nil when it cannot be read (it is not a video, or it is gone).
    static func duration(of url: URL) async -> TimeInterval? {
        guard let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite, seconds > 0 else {
            return nil
        }
        return seconds
    }
}
