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
    /// Partial files with nothing in them at all: the app died before the writer put a byte in
    /// them. Removed, so they are not found again at every launch.
    var discarded = 0
    /// Files of ours that could not be made into a recording and were left where they are: one that
    /// could not be read, one with data in it and no index to play it by, one whose length could not
    /// be read, a conversion that failed. Something of the person's that did not come back.
    var failed = 0
    /// Files that were left alone on purpose: a recording being written right now, a movie that is
    /// not fragmented, a `.recording.mp4` with no partial movie beside it. They are not ours to touch.
    var skipped = 0
    /// Leftovers of a conversion that was cut short, which are removed.
    var scratchRemoved = 0
}

/// The partial files this process is writing or finishing. Recovery looks at every `*.recording.mov`
/// in a folder, and one that a recording is writing right now looks exactly like one a crash left
/// behind: the only way to tell them apart is to know which ones are alive.
///
/// A partial that was abandoned because stopping did not finish in time stays here for the rest of
/// the process: the writer may still be closing it, and the next launch finishes it.
final class LivePartials: @unchecked Sendable {
    static let shared = LivePartials()

    private let lock = NSLock()
    private var paths: Set<String> = []

    /// The partial for a recording that wants `destination`, with the name that is free: neither the
    /// final file, nor its partial, nor its conversion leftover exists, and no recording of this
    /// process holds it. The partial is registered before this returns, so two recordings that ask
    /// for the same name at once get different ones.
    func reserve(destination: URL) -> (final: URL, partial: URL) {
        let directory = destination.deletingLastPathComponent()
        let base = destination.deletingPathExtension().lastPathComponent
        lock.lock()
        defer { lock.unlock() }
        let name = ScreenRecordingFileNames.finalName(base: base) { name in
            let url = directory.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) || paths.contains(Self.key(url))
        }
        let final = directory.appendingPathComponent(name)
        let partial = directory.appendingPathComponent(ScreenRecordingFileNames.partialName(forFinal: name))
        paths.insert(Self.key(partial))
        return (final, partial)
    }

    /// Takes a partial that already exists, to finish it. False when something else holds it.
    func claim(_ partial: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return paths.insert(Self.key(partial)).inserted
    }

    func release(_ partial: URL) {
        lock.lock()
        defer { lock.unlock() }
        paths.remove(Self.key(partial))
    }

    func contains(_ partial: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return paths.contains(Self.key(partial))
    }

    /// The same file under any spelling of its folder (`/tmp` and `/private/tmp`).
    private static func key(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
    }
}

/// Turns the movie a recording is written to into the MP4 that is shared, and finishes the
/// recordings an app that died left behind.
@available(macOS 15.0, *)
enum ScreenRecorderFinisher {
    /// The movie as an MP4 whose index is at the front, written with no re-encode: the pictures and
    /// the sound are copied as they are. Written beside `destination` under another name and moved
    /// into place when whole, so a final name never holds half a file.
    ///
    /// There is no time limit: an hour of recording takes a while, and the copy is the one thing
    /// that is worth waiting for. `progress` hears how far it is (0 to 1) as it goes.
    static func makeMP4(from movie: URL, to destination: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let directory = destination.deletingLastPathComponent()
        let scratch = directory.appendingPathComponent(ScreenRecordingFileNames.scratchName(forFinal: destination.lastPathComponent))
        // Names are reserved free of leftovers, so a file here was put there by someone else.
        guard !FileManager.default.fileExists(atPath: scratch.path) else { throw FinisherError.scratchInTheWay }

        let asset = AVURLAsset(url: movie)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw FinisherError.noExportSession
        }
        // The index goes first, so a player can start before the whole file has been downloaded.
        session.shouldOptimizeForNetworkUse = true
        let states = session.states(updateInterval: 0.5)
        let watcher = progress.map { report in
            Task {
                for await state in states {
                    if case .exporting(let exported) = state { report(exported.fractionCompleted) }
                }
            }
        }
        defer { watcher?.cancel() }
        do {
            try await session.export(to: scratch, as: .mp4)
            try FileManager.default.moveItem(at: scratch, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw error
        }
    }

    /// The first name `base` can have in `directory`: the final file, its partial one and its
    /// conversion leftover are all free. `ignoring` is a file that does not count, the partial one
    /// being finished.
    static func freeFileName(base: String, in directory: URL, ignoring: String? = nil) -> String {
        ScreenRecordingFileNames.finalName(base: base) { name in
            name != ignoring && FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
    }

    /// Finishes the partial recordings in `folder` that nothing is writing. Meant for the app to call
    /// at launch, and safe to call at any time: a recording in this process holds its partial in
    /// `LivePartials`, and recovery leaves it alone.
    ///
    /// Only deletes what is affirmatively ours and affirmatively empty. What the facts do not settle is
    /// left where it is and counted (see `ScreenRecordingRecovery`).
    static func recover(in folder: URL) async -> RecoveryReport {
        var report = RecoveryReport()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let live = LivePartials.shared

        // A conversion cut short leaves its scratch file, and the movie it came from is beside it.
        for name in ScreenRecordingFileNames.scratchFiles(in: names) {
            let movie = ScreenRecordingFileNames.partialName(forScratch: name).map { folder.appendingPathComponent($0) }
            let decision = ScreenRecordingRecovery.decideScratch(
                siblingMovieExists: movie.map { FileManager.default.fileExists(atPath: $0.path) } ?? false,
                siblingMovieIsInUse: movie.map { live.contains($0) } ?? false
            )
            switch decision {
            case .remove:
                if (try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))) != nil {
                    report.scratchRemoved += 1
                } else {
                    report.failed += 1
                }
            case .leave:
                report.skipped += 1
            }
        }

        for name in ScreenRecordingFileNames.partials(in: names) {
            let movie = folder.appendingPathComponent(name)
            // Held while it is looked at and finished, so that two recoveries do not take the same file.
            let isHeld = live.claim(movie)
            defer { if isHeld { live.release(movie) } }

            let facts = await facts(of: movie, isInUse: !isHeld)
            switch ScreenRecordingRecovery.decide(facts) {
            case .convert:
                await convert(movie: movie, named: name, in: folder, duration: facts.duration ?? 0, into: &report)
            case .discard:
                if (try? FileManager.default.removeItem(at: movie)) != nil { report.discarded += 1 } else { report.failed += 1 }
            case .leave(let reason):
                if reason.isFailure { report.failed += 1 } else { report.skipped += 1 }
            }
        }
        return report
    }

    private static func facts(of movie: URL, isInUse: Bool) async -> ScreenRecordingRecovery.PartialFacts {
        let size = (try? FileManager.default.attributesOfItem(atPath: movie.path)[.size] as? NSNumber)??.int64Value
        guard let size, let layout = try? MovieAtoms.layout(of: movie) else {
            return ScreenRecordingRecovery.PartialFacts(layout: .unreadable, bytes: 0, isInUse: isInUse)
        }
        // The length is asked of a movie that has an index and of nothing else: it is the one question
        // that needs the framework, and it means nothing for a file with no index.
        var duration: TimeInterval?
        if layout.hasMovieHeader, !isInUse {
            duration = try? await AVURLAsset(url: movie).load(.duration).seconds
        }
        return ScreenRecordingRecovery.PartialFacts(layout: .read(layout), bytes: size, duration: duration, isInUse: isInUse)
    }

    private static func convert(
        movie: URL, named name: String, in folder: URL, duration: TimeInterval, into report: inout RecoveryReport
    ) async {
        guard let finalName = ScreenRecordingFileNames.finalName(forPartial: name) else { return }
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
}

enum FinisherError: LocalizedError {
    case noExportSession
    case scratchInTheWay

    var errorDescription: String? {
        switch self {
        case .noExportSession: "The recording could not be converted to an MP4."
        case .scratchInTheWay: "A file is where the conversion needs to write."
        }
    }
}
