@preconcurrency import AVFoundation
import Foundation
import TaskBarCore

/// A recording found unfinished in a folder and made into a file.
struct RecoveredRecording: Sendable, Equatable {
    var file: URL
    var duration: TimeInterval
    var bytes: Int64
}

/// What `ScreenRecorderFinisher.recover(in:)` did.
struct RecoveryReport: Sendable, Equatable {
    var recovered: [RecoveredRecording] = []
    /// Partial files with nothing in them to play: the app died before the first fragment was
    /// written. Removed, so they are not found again at every launch.
    var discarded = 0
    /// Partial files that could not be made into a recording. Left where they are.
    var failed = 0
    /// Leftovers of a conversion that was cut short, which are removed.
    var scratchRemoved = 0
}

/// Turns the movie a recording is written to into the MP4 that is shared, and finishes the
/// recordings an app that died left behind.
@available(macOS 15.0, *)
enum ScreenRecorderFinisher {
    /// The movie as an MP4 whose index is at the front, written with no re-encode: the pictures and
    /// the sound are copied as they are. Written beside `destination` under another name and moved
    /// into place when whole, so a final name never holds half a file.
    static func makeMP4(from movie: URL, to destination: URL) async throws {
        let directory = destination.deletingLastPathComponent()
        let scratch = directory.appendingPathComponent(ScreenRecordingFileNames.scratchName(forFinal: destination.lastPathComponent))
        try? FileManager.default.removeItem(at: scratch)

        let asset = AVURLAsset(url: movie)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw FinisherError.noExportSession
        }
        // The index goes first, so a player can start before the whole file has been downloaded.
        session.shouldOptimizeForNetworkUse = true
        do {
            try await session.export(to: scratch, as: .mp4)
            try FileManager.default.moveItem(at: scratch, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw error
        }
    }

    /// The first name `base` can have in `directory`: the final file and its partial one are both
    /// free. `ignoring` is a file that does not count, the partial one being finished.
    static func freeFileName(base: String, in directory: URL, ignoring: String? = nil) -> String {
        ScreenRecordingFileNames.finalName(base: base) { name in
            name != ignoring && FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
    }

    /// Finishes every partial recording in `folder`. Meant for the app to call at launch, and safe
    /// to call at any time that no recording is being written there.
    static func recover(in folder: URL) async -> RecoveryReport {
        var report = RecoveryReport()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []

        // A conversion cut short leaves its scratch file; the movie it came from is still there.
        for name in ScreenRecordingFileNames.scratchFiles(in: names) {
            if (try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))) != nil {
                report.scratchRemoved += 1
            }
        }

        for name in ScreenRecordingFileNames.partials(in: names) {
            let movie = folder.appendingPathComponent(name)
            guard let layout = try? MovieAtoms.layout(of: movie), layout.hasMovieHeader,
                  let duration = try? await AVURLAsset(url: movie).load(.duration).seconds, duration > 0
            else {
                // No index at all, or an index with no time in it: the first fragment never reached the disk.
                if (try? FileManager.default.removeItem(at: movie)) != nil { report.discarded += 1 } else { report.failed += 1 }
                continue
            }
            guard let finalName = ScreenRecordingFileNames.finalName(forPartial: name) else { continue }
            let base = URL(fileURLWithPath: finalName).deletingPathExtension().lastPathComponent
            let destination = folder.appendingPathComponent(freeFileName(base: base, in: folder, ignoring: name))
            do {
                try await makeMP4(from: movie, to: destination)
                try? FileManager.default.removeItem(at: movie)
                let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)??.int64Value ?? 0
                let seconds = (try? await AVURLAsset(url: destination).load(.duration).seconds) ?? duration
                report.recovered.append(RecoveredRecording(file: destination, duration: seconds, bytes: size))
            } catch {
                Log.recording.error("a partial recording could not be finished: \(Log.describe(error), privacy: .public)")
                report.failed += 1
            }
        }
        return report
    }
}

enum FinisherError: LocalizedError {
    case noExportSession

    var errorDescription: String? {
        switch self {
        case .noExportSession: "The recording could not be converted to an MP4."
        }
    }
}
