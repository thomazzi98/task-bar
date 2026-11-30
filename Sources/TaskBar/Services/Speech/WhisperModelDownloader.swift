import Foundation
import TaskBarCore

/// Downloads the speech model into TaskBar's own folder, after the person pressed Download.
///
/// One URL, shown to them before it starts (`WhisperModelDownload.url`), nothing sent along with the
/// request, progress while it runs, and checks at the end: the file is only put in its place once it
/// is the size the server announced, within two percent of the size of the model, and starts with the
/// marker whisper.cpp models start with (`WhisperModelDownload.verify`). A transfer that is cancelled
/// or fails leaves nothing behind. It does not resume: 574 MB is a few minutes, and a half file is
/// not worth keeping.
final class WhisperModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable, Equatable {
        case progress(received: Int64, total: Int64?)
        case finished
        case cancelled
        case failed(String)
    }

    private let destination: URL
    private let source: URL
    private let onEvent: @Sendable (Event) -> Void
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var hasReported = false

    /// - Parameter source: where the model comes from. The one the person was shown, except in the
    ///   developer check, which serves a file from this Mac to see what is kept and what is refused.
    init(destination: URL, source: URL = WhisperModelDownload.url, onEvent: @escaping @Sendable (Event) -> Void) {
        self.source = source
        self.destination = destination
        self.onEvent = onEvent
    }

    func start() {
        // Room first: a download that fills the disk part-way is worse than a refusal.
        if let available = Self.availableBytes(at: destination.deletingLastPathComponent()),
           !WhisperModelDownload.hasRoom(available: available) {
            report(.failed("There is not enough free space on this Mac: the model needs \(WhisperModelDownload.sizeText) and a little more."))
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            report(.failed("The folder for the model could not be created."))
            return
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: source)
        request.setValue("TaskBar", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        lock.withLock {
            self.session = session
            self.task = task
        }
        task.resume()
    }

    func cancel() {
        lock.withLock { task }?.cancel()
    }

    private func report(_ event: Event) {
        let first = lock.withLock { () -> Bool in
            switch event {
            case .progress: return true
            default:
                defer { hasReported = true }
                return !hasReported
            }
        }
        guard first else { return }
        onEvent(event)
        if case .progress = event { return }
        lock.withLock { session }?.finishTasksAndInvalidate()
    }

    private static func availableBytes(at folder: URL) -> Int64? {
        // The folder may not exist yet: ask about the nearest one that does.
        var probe = folder
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe.deleteLastPathComponent()
        }
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        report(.progress(received: totalBytesWritten, total: totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let fileManager = FileManager.default
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            report(.failed("The download was refused (HTTP \(status))."))
            return
        }
        let received = (try? fileManager.attributesOfItem(atPath: location.path)[.size] as? Int64) ?? 0
        let reported = downloadTask.response?.expectedContentLength
        let header = WhisperModelFormat.header(ofFileAt: location) ?? Data()
        switch WhisperModelDownload.verify(
            received: received, reportedLength: reported.flatMap { $0 > 0 ? $0 : nil }, header: header
        ) {
        case .wrongSize(let received, _):
            report(.failed(
                "What arrived is \(Formatting.bytes(UInt64(max(received, 0)))) and the model is about \(WhisperModelDownload.sizeText). It was not kept."
            ))
            return
        case .notAModel:
            report(.failed("What arrived is not a whisper.cpp model: it does not start with the marker those files have. It was not kept."))
            return
        case .complete:
            break
        }

        // Moved beside its destination first, so that the last step is a rename on one volume and
        // the model is never there half written.
        let partial = WhisperModelDownload.partialFile(for: destination)
        do {
            try? fileManager.removeItem(at: partial)
            try fileManager.moveItem(at: location, to: partial)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: partial.path)
            _ = try fileManager.replaceItemAt(destination, withItemAt: partial)
        } catch {
            try? fileManager.removeItem(at: partial)
            report(.failed("The model could not be saved in its folder."))
            return
        }
        report(.finished)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as? URLError)?.code == .cancelled {
            report(.cancelled)
        } else {
            report(.failed("The download stopped: \((error as? URLError)?.localizedDescription ?? "the connection was lost")."))
        }
    }
}
