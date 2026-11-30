import Foundation

/// Finds whisper.cpp's `whisper-server` and a model file on this Mac, the way `ClaudeCLILocator`
/// finds the Claude CLI: an environment override for developers, what the person chose in Settings,
/// then the usual places.
public enum WhisperLocator {
    /// Names the `whisper-server` binary to use instead of the usual candidates, for a developer or
    /// a test that points the app at a build of its own.
    public static let serverOverrideVariable = "TASKBAR_WHISPER_SERVER"
    /// Names the model file to use instead of the usual candidates.
    public static let modelOverrideVariable = "TASKBAR_WHISPER_MODEL"

    /// The `whisper-server` binary: the override, else `customPath` (Settings), else Homebrew's.
    /// A path that is not an executable file is ignored rather than trusted, so a stale setting
    /// cannot hide a working install.
    public static func locateServer(
        customPath: String = "",
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        var candidates: [URL] = []
        for path in [environment[serverOverrideVariable] ?? "", customPath] {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { candidates.append(URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)) }
        }
        candidates += [
            URL(fileURLWithPath: "/opt/homebrew/bin/whisper-server"),
            URL(fileURLWithPath: "/usr/local/bin/whisper-server"),
            home.appendingPathComponent(".local/bin/whisper-server")
        ]
        return candidates.first { isExecutableFile($0, fileManager: fileManager) }
    }

    /// The model file: the override, else `customPath` (Settings), else the one TaskBar downloads.
    public static func locateModel(
        customPath: String = "",
        modelsDirectory: URL,
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        var candidates: [URL] = []
        for path in [environment[modelOverrideVariable] ?? "", customPath] {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { candidates.append(URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)) }
        }
        candidates.append(modelsDirectory.appendingPathComponent(WhisperModelDownload.fileName))
        return candidates.first { url in
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
                && fileManager.isReadableFile(atPath: url.path)
        }
    }

    private static func isExecutableFile(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && fileManager.isExecutableFile(atPath: url.path)
    }
}

/// Whether Whisper can run on this Mac, and what is missing when it cannot.
public enum WhisperAvailability: Equatable, Sendable {
    case ready(server: URL, model: URL)
    case missingServer
    case missingModel
    case missingBoth

    public init(server: URL?, model: URL?) {
        switch (server, model) {
        case let (server?, model?): self = .ready(server: server, model: model)
        case (nil, .some): self = .missingServer
        case (.some, nil): self = .missingModel
        case (nil, nil): self = .missingBoth
        }
    }

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var needsServer: Bool { self == .missingServer || self == .missingBoth }
    public var needsModel: Bool { self == .missingModel || self == .missingBoth }

    /// The command that installs the server.
    public static let installCommand = "brew install whisper-cpp"

    /// What is missing, in plain words, for the Settings row. Nil when nothing is.
    public var missingText: String? {
        switch self {
        case .ready: nil
        case .missingServer: "whisper-server is not installed. Run `\(Self.installCommand)` in a terminal."
        case .missingModel: "The speech model is not on this Mac yet."
        case .missingBoth: "whisper-server and the speech model are not on this Mac yet."
        }
    }
}

/// The model TaskBar offers to download, and the checks on what arrives.
///
/// `large-v3-turbo` quantised to 5 bits: 574 MB, and on Portuguese with English technical terms it
/// finds about nine in ten of them where the system recogniser finds about six in ten.
public enum WhisperModelDownload {
    public static let fileName = "ggml-large-v3-turbo-q5_0.bin"
    /// Shown to the person before anything is downloaded.
    public static let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")
        ?? URL(fileURLWithPath: "/")
    /// The size of the published file, in bytes.
    public static let expectedBytes: Int64 = 574_041_195

    /// The hosting service the file is fetched from, for the line that says where it comes from.
    public static var host: String { url.host ?? "" }

    public enum Verdict: Equatable, Sendable {
        case complete
        /// The file is not the size it should be: a connection that dropped, or a file that changed.
        case wrongSize(received: Int64, expected: Int64)
    }

    /// Whether `received` bytes make the whole file. The server's own `Content-Length`, when it
    /// sent one, wins over the size this app was built with, because the published file can be
    /// replaced; a transfer that ends short of either is not kept.
    public static func verify(received: Int64, reportedLength: Int64?) -> Verdict {
        let expected = reportedLength.flatMap { $0 > 0 ? $0 : nil } ?? expectedBytes
        return received == expected ? .complete : .wrongSize(received: received, expected: expected)
    }

    /// Whether a volume with `available` bytes free has room for the model and a margin. A download
    /// that fills the disk part-way is worse than one that is refused.
    public static func hasRoom(available: Int64) -> Bool {
        available >= expectedBytes + 300_000_000
    }

    /// Where a download is written until it is complete, next to its destination so the final step
    /// is a rename on the same volume.
    public static func partialFile(for destination: URL) -> URL {
        destination.appendingPathExtension("download")
    }

    /// "574 MB", for the row that offers it. Decimal megabytes, which is how the model's page
    /// lists it; `Formatting.bytes` counts in binary units and would say 547.
    public static var sizeText: String { "\(Int((Double(expectedBytes) / 1_000_000).rounded())) MB" }
}
