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

    /// The model file: the override, else `customPath` (Settings), else the one TaskBar downloads. A
    /// file that is not a whisper.cpp model is ignored like one that is not there, so that "ready" is
    /// never said of a file the server would refuse to load.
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
                && WhisperModelFormat.inspect(fileAt: url) == .model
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

    /// What the "Improve finished text with Whisper" switch shows.
    public struct Switch: Equatable, Sendable {
        /// What the person chose, whatever is installed: a setting that was on stays on and stays visible
        /// when a file goes missing, so that it is not switched off behind their back (an unplugged
        /// drive is not a decision) and is not switched on again unseen when the file comes back.
        public var isOn: Bool
        /// Off and unavailable cannot be turned on; on can always be turned off.
        public var isEnabled: Bool
        /// Why it is not working, when that is so.
        public var caption: String?
    }

    /// The switch for the setting `stored`, given what is on this Mac.
    public func switchState(stored: Bool) -> Switch {
        guard let missing = missingText else { return Switch(isOn: stored, isEnabled: true, caption: nil) }
        if stored {
            return Switch(
                isOn: true, isEnabled: true,
                caption: "Switched on, but not available now: \(missing) It starts working as soon as both are here."
            )
        }
        return Switch(isOn: false, isEnabled: false, caption: "\(missing) It can be switched on once both are here.")
    }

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

/// What a whisper.cpp model file looks like from the outside: it starts with the four bytes `lmgg`
/// (the `ggml` marker as it lies in the file, little-endian). Read from the model TaskBar offers,
/// `ggml-large-v3-turbo-q5_0.bin`, and the same in every model the project publishes. It is a cheap
/// way to tell a model from an error page, a text file or another program's data, not a proof that
/// the file is whole; the size covers that.
public enum WhisperModelFormat {
    public static let magic = Data([0x6c, 0x6d, 0x67, 0x67])

    public enum Inspection: Equatable, Sendable {
        case model
        /// A file that can be read and does not start with the marker.
        case notAModel
        case unreadable
    }

    public static func isModel(header: Data) -> Bool {
        header.starts(with: magic)
    }

    /// The first bytes of a file, as many as the marker needs. Empty when it cannot be read.
    public static func header(ofFileAt url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: magic.count)) ?? Data()
    }

    public static func inspect(fileAt url: URL) -> Inspection {
        guard let header = header(ofFileAt: url) else { return .unreadable }
        return isModel(header: header) ? .model : .notAModel
    }
}

/// Telling `whisper-server` from any other program a person might choose in its place, without
/// starting a server: the program is run once with `--help`, which it answers and exits, and its
/// answer is read.
public enum WhisperServerCheck {
    public static let arguments = ["--help"]
    /// A server answers at once; a program that does something else with an argument it does not know
    /// is not waited for.
    public static let timeout: TimeInterval = 5

    /// Whether the help text is `whisper-server`'s: the flags TaskBar starts it with, and at least one
    /// that other servers (`llama-server` has `--host`, `--port` and `--model` too) do not have.
    public static func looksLikeWhisperServer(helpOutput: String) -> Bool {
        let required = ["--host", "--port", "--model"]
        let only = ["--inference-path", "--convert", "--language"]
        return required.allSatisfy { helpOutput.contains($0) } && only.contains { helpOutput.contains($0) }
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

    /// How far from `expectedBytes` the size of what arrived may be: two percent, about 11 MB. A
    /// republished file of the same model differs by far less than that; an error page, another model
    /// or a file that changed into something else does not.
    public static let sizeTolerance = 0.02

    public enum Verdict: Equatable, Sendable {
        case complete
        /// The file is not the size it should be: a connection that dropped, or a file that changed.
        /// `expected` is what it was measured against: the size the server announced when the transfer
        /// ended short of it, else the size of the model TaskBar offers.
        case wrongSize(received: Int64, expected: Int64)
        /// The right size, but not a whisper.cpp model: it does not start with `WhisperModelFormat.magic`.
        case notAModel
    }

    /// Whether what arrived is the model. Three things must hold, and the server's word is only one
    /// of them: a transfer that ended short of the length the server announced is incomplete; the
    /// size must be the model's within `sizeTolerance` (a server that announces any length for any
    /// body proves nothing); and the file must start with the marker whisper.cpp models start with.
    public static func verify(received: Int64, reportedLength: Int64?, header: Data) -> Verdict {
        if let reported = reportedLength, reported > 0, received != reported {
            return .wrongSize(received: received, expected: reported)
        }
        let allowed = Double(expectedBytes) * sizeTolerance
        guard abs(Double(received - expectedBytes)) <= allowed else {
            return .wrongSize(received: received, expected: expectedBytes)
        }
        return WhisperModelFormat.isModel(header: header) ? .complete : .notAModel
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
