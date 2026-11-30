import Foundation

/// How TaskBar starts `whisper-server` and talks to it. Pure: the process and the sockets are the
/// app's, so the arguments, the request bytes and the answer's reading can be tested.
public enum WhisperServerProtocol {
    public static let host = "127.0.0.1"
    /// Threads the measurement used. Four is the server's own default, written down so a newer
    /// default cannot change what was measured.
    public static let threads = 4

    /// The command line. The server is bound to this machine only, to the port TaskBar picked.
    ///
    /// `--convert` is never passed: it makes the server write each upload to a temporary file and
    /// run ffmpeg on it, and without it the audio is decoded from the request's memory. That is
    /// what keeps "the meeting never writes audio" true.
    public static func arguments(model: URL, port: Int) -> [String] {
        ["-m", model.path, "--host", host, "--port", String(port), "-t", String(threads)]
    }

    /// `http://127.0.0.1:<port>/<path>`.
    public static func url(port: Int, path: String) -> URL? {
        URL(string: "http://\(host):\(port)\(path)")
    }

    public static let healthPath = "/health"
    public static let inferencePath = "/inference"

    // MARK: Supervision

    /// The shell script that runs the server so that it cannot outlive TaskBar.
    ///
    /// The server is started in the background of a small shell whose standard input is the pipe
    /// TaskBar holds the other end of. That end closes when TaskBar stops the server, quits or
    /// crashes, and the shell, which is blocked reading it and uses no processor while it waits,
    /// then stops the server. It has nothing to poll and nothing to leave behind: a crash of the
    /// app, which no signal handler can answer, ends the server within a moment. A stop signal sent
    /// to the shell is passed on to the server too.
    ///
    /// The first line it prints is `pid <n>`, the server's own process id.
    public static let supervisorScript = """
    "$@" </dev/null &
    child=$!
    echo "pid $child"
    exec 3<&0
    ( read -r _ <&3; kill "$child" 2>/dev/null ) &
    reader=$!
    trap 'kill "$child" 2>/dev/null' TERM INT HUP
    wait "$child"
    status=$?
    kill "$reader" 2>/dev/null
    exit "$status"
    """

    /// What to launch to run `command` under the supervisor: the shell, and the script followed by the
    /// command as its own arguments (so a path with spaces needs no quoting).
    public static func supervised(_ command: URL, arguments: [String]) -> (executable: URL, arguments: [String]) {
        (URL(fileURLWithPath: "/bin/sh"), ["-c", supervisorScript, "whisper-supervisor", command.path] + arguments)
    }

    /// The server's process id from the first line the supervisor prints.
    public static func processIdentifier(fromSupervisorLine line: String) -> Int32? {
        let parts = line.split(separator: " ")
        guard parts.count == 2, parts[0] == "pid", let value = Int32(parts[1]), value > 1 else { return nil }
        return value
    }

    /// The `language` field for a meeting language: the server wants the two-letter code.
    public static func languageCode(for language: MeetingLanguage) -> String {
        switch language {
        case .portugueseBrazil: "pt"
        case .englishUS: "en"
        }
    }

    // MARK: Request

    /// One transcription request: the audio as a WAV file, and the fields that shape it.
    public struct Request: Sendable, Equatable {
        public var wav: Data
        /// Two-letter code, or `auto`.
        public var language: String
        /// Terms the model should spell right. Only honoured per request: the server ignores a
        /// prompt given on its command line once a context limit is set, and TaskBar sets none.
        public var prompt: String?

        public init(wav: Data, language: String, prompt: String? = nil) {
            self.wav = wav
            self.language = language
            self.prompt = prompt
        }
    }

    /// A `multipart/form-data` body, and the content type that goes with it.
    public struct EncodedRequest: Sendable, Equatable {
        public var contentType: String
        public var body: Data
    }

    /// The request as the server reads it. Greedy decoding with no temperature fallback: a
    /// fallback re-decodes hard audio several times, which costs seconds the live view cannot spare.
    public static func encode(_ request: Request, boundary: String = "TaskBar-\(UUID().uuidString)") -> EncodedRequest {
        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        func field(_ name: String, _ value: String) {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }

        field("response_format", "json")
        field("temperature", "0.0")
        field("temperature_inc", "0.0")
        field("language", request.language)
        if let prompt = request.prompt, !prompt.isEmpty { field("prompt", prompt) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(request.wav)
        append("\r\n--\(boundary)--\r\n")
        return EncodedRequest(contentType: "multipart/form-data; boundary=\(boundary)", body: body)
    }

    // MARK: Response

    public enum ResponseError: Error, Equatable, LocalizedError {
        /// The server answered, but not with the JSON it should.
        case unreadable
        /// The server reported a failure of its own.
        case server(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable: "whisper-server sent an answer that could not be read."
            case .server(let message): "whisper-server said: \(message)"
            }
        }
    }

    /// The text of an answer, trimmed. An empty one is a valid answer (there was no speech).
    public static func parse(_ data: Data) throws -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ResponseError.unreadable
        }
        if let message = object["error"] as? String { throw ResponseError.server(message) }
        guard let text = object["text"] as? String else { throw ResponseError.unreadable }
        return text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// 16-bit mono PCM as a WAV file, which is what `whisper-server` reads from memory.
public enum WAVEncoder {
    public static func encode(_ samples: [Int16], sampleRate: Int = 16_000) -> Data {
        let dataBytes = samples.count * 2
        var data = Data(capacity: 44 + dataBytes)
        func append(_ text: String) { data.append(Data(text.utf8)) }
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }

        append("RIFF")
        append32(UInt32(36 + dataBytes))
        append("WAVE")
        append("fmt ")
        append32(16)
        append16(1) // PCM
        append16(1) // mono
        append32(UInt32(sampleRate))
        append32(UInt32(sampleRate * 2))
        append16(2)
        append16(16)
        append("data")
        append32(UInt32(dataBytes))
        samples.withUnsafeBytes { raw in
            if raw.baseAddress != nil, !samples.isEmpty {
                // Little-endian on every Mac that runs this app, so the samples go out as they are.
                data.append(contentsOf: raw)
            }
        }
        return data
    }
}
