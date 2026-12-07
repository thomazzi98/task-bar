import Foundation
import TaskBarCore

/// `--whisper-download-check --from <url> --to <folder>`: the model's download, through the real
/// downloader and the checks it makes before keeping anything, from a URL of the developer's choosing
/// (a file served from this Mac) into a folder of theirs. It says whether the file was kept or refused
/// and why, and what is left in the folder, so that a body of the wrong size, a page that is not a model
/// and the real model can each be tried without the network.
@MainActor
enum WhisperDownloadCheck {
    static func run(source: URL, folder: URL) async throws {
        let destination = folder.appendingPathComponent(WhisperModelDownload.fileName)
        print("downloading \(source.absoluteString) into \(folder.path)")
        fflush(stdout)

        let (events, continuation) = AsyncStream<WhisperModelDownloader.Event>.makeStream()
        let downloader = WhisperModelDownloader(destination: destination, source: source) { continuation.yield($0) }
        let started = ContinuousClock.now
        downloader.start()

        var outcome = "no answer"
        var lastReport = started
        loop: for await event in events {
            switch event {
            case .progress(let received, let total):
                // A line every few seconds, not one per chunk.
                if ContinuousClock.now - lastReport >= .seconds(5) {
                    lastReport = ContinuousClock.now
                    print("  \(Formatting.bytes(UInt64(max(received, 0)))) of \(total.map { Formatting.bytes(UInt64(max($0, 0))) } ?? "?")")
                    fflush(stdout)
                }
            case .finished:
                outcome = "kept"
                break loop
            case .cancelled:
                outcome = "cancelled"
                break loop
            case .failed(let reason):
                outcome = "refused: \(reason)"
                break loop
            }
        }
        continuation.finish()

        let took = ContinuousClock.now - started
        print(String(format: "result after %.1f s: %@", Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18, outcome))
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? nil
        print("model in place: \(size.map { "yes, \($0) bytes" } ?? "no")")
        if let size, WhisperModelFormat.inspect(fileAt: destination) == .model {
            print("it starts with the whisper.cpp marker, and is \(size == WhisperModelDownload.expectedBytes ? "exactly" : "not exactly") the size of the published file")
        }
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0 != WhisperModelDownload.fileName }
        print("other files left in the folder: \(leftovers.isEmpty ? "none" : leftovers.joined(separator: ", "))")
    }
}
