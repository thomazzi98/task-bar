import Foundation

/// What the remote view's server keeps of a request: the method, the path without its query, and
/// the headers. Nothing else of it is ever looked at.
public struct RemoteRequest: Equatable, Sendable {
    public var method: String
    public var path: String
    public var query: String?
    /// Names in lower case. A name sent twice is joined with ", ".
    public var headers: [String: String]

    public init(method: String, path: String, query: String? = nil, headers: [String: String] = [:]) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
    }
}

/// Why a request was turned away before it was routed.
public enum RemoteRejection: Equatable, Sendable {
    /// Not HTTP, or HTTP that does not follow the rules this server holds to.
    case malformed
    case uriTooLong
    /// The head is longer, or has more headers, than the server reads.
    case headTooLarge
    case unsupportedVersion
    /// A body or a transfer coding: the view only answers GET, which has none.
    case hasBody
}

public enum RemoteParseResult: Equatable, Sendable {
    /// The head is not complete yet.
    case needMore
    case request(RemoteRequest)
    case rejected(RemoteRejection)
}

/// Reads the head of one HTTP request, a few bytes at a time, within hard limits.
///
/// The server is a page on the local network that holds meeting content, so it is strict instead of
/// forgiving: the head has a size and a header count, line ends are CRLF and nothing else, a byte
/// that is not printable ASCII ends the conversation at once, and a request that carries a body is
/// refused because nothing here reads one. Once it has an answer, `feed` keeps giving that answer.
public struct RemoteRequestParser: Sendable {
    /// The head, request line and headers together, up to and including the blank line.
    public static let maxHeadBytes = 4096
    public static let maxLineBytes = 2048
    public static let maxTargetBytes = 512
    public static let maxHeaders = 24

    private var buffer: [UInt8] = []
    private var result: RemoteParseResult?

    public init() {}

    public mutating func feed(_ bytes: some Sequence<UInt8>) -> RemoteParseResult {
        if let result { return result }
        let incoming = Array(bytes)
        // A TLS hello or any other binary sent to this port is not worth waiting for more of.
        if incoming.contains(where: { !Self.isAllowed($0) }) { return finish(.rejected(.malformed)) }
        buffer.append(contentsOf: incoming)

        guard let end = Self.endOfHead(in: buffer.prefix(Self.maxHeadBytes)) else {
            return buffer.count >= Self.maxHeadBytes ? finish(.rejected(.headTooLarge)) : .needMore
        }
        return finish(Self.parse(head: Array(buffer[..<end])))
    }

    private mutating func finish(_ outcome: RemoteParseResult) -> RemoteParseResult {
        result = outcome
        return outcome
    }

    // MARK: Parsing

    /// Printable ASCII, tab, and the two bytes of a line end. Everything else, including NUL, other
    /// control bytes and anything above 0x7E, is refused.
    private static func isAllowed(_ byte: UInt8) -> Bool {
        byte == 0x09 || byte == 0x0A || byte == 0x0D || (0x20...0x7E).contains(byte)
    }

    /// The index just past the first blank line (CRLF CRLF), or nil.
    private static func endOfHead(in bytes: ArraySlice<UInt8>) -> Int? {
        guard bytes.count >= 4 else { return nil }
        var index = bytes.startIndex
        let last = bytes.endIndex - 4
        while index <= last {
            if bytes[index] == 0x0D, bytes[index + 1] == 0x0A, bytes[index + 2] == 0x0D, bytes[index + 3] == 0x0A {
                return index + 4
            }
            index += 1
        }
        return nil
    }

    private static func parse(head: [UInt8]) -> RemoteParseResult {
        // The blank line that ends the head is not a line of it.
        let body = Array(head.dropLast(4))
        var lines: [[UInt8]] = []
        var current: [UInt8] = []
        var index = 0
        while index < body.count {
            let byte = body[index]
            if byte == 0x0D {
                // A CR is only ever the first half of a CRLF.
                guard index + 1 < body.count, body[index + 1] == 0x0A else { return .rejected(.malformed) }
                lines.append(current)
                current = []
                index += 2
                continue
            }
            if byte == 0x0A { return .rejected(.malformed) }
            current.append(byte)
            index += 1
        }
        lines.append(current)

        guard let requestLine = lines.first, !requestLine.isEmpty else { return .rejected(.malformed) }
        if requestLine.count > maxLineBytes { return .rejected(.uriTooLong) }
        let headerLines = Array(lines.dropFirst())
        if headerLines.count > maxHeaders { return .rejected(.headTooLarge) }

        let parts = requestLine.split(separator: 0x20, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        guard parts.count == 3 else { return .rejected(.malformed) }
        let method = parts[0]
        let target = parts[1]
        let version = parts[2]

        guard (1...16).contains(method.utf8.count), method.utf8.allSatisfy({ (0x41...0x5A).contains($0) }) else {
            return .rejected(.malformed)
        }
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return .rejected(version.hasPrefix("HTTP/") ? .unsupportedVersion : .malformed)
        }
        if target.utf8.count > maxTargetBytes { return .rejected(.uriTooLong) }
        guard target.hasPrefix("/"), !target.contains("#") else { return .rejected(.malformed) }

        var headers: [String: String] = [:]
        for line in headerLines {
            if line.count > maxLineBytes { return .rejected(.headTooLarge) }
            // A line that starts with white space continues the one before it, which is how a header
            // is smuggled past a check on the first line. It is refused, not unfolded.
            guard let first = line.first, first != 0x20, first != 0x09 else { return .rejected(.malformed) }
            guard let colon = line.firstIndex(of: 0x3A), colon > 0 else { return .rejected(.malformed) }
            let name = line[..<colon]
            guard name.allSatisfy(isTokenCharacter) else { return .rejected(.malformed) }
            let value = String(decoding: line[(colon + 1)...], as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            let key = String(decoding: name, as: UTF8.self).lowercased()
            headers[key] = headers[key].map { $0 + ", " + value } ?? value
        }

        if headers["transfer-encoding"] != nil { return .rejected(.hasBody) }
        if let length = headers["content-length"], length != "0" { return .rejected(.hasBody) }

        let split = target.firstIndex(of: "?")
        let path = split.map { String(target[..<$0]) } ?? target
        let query = split.map { String(target[target.index(after: $0)...]) }
        return .request(RemoteRequest(method: method, path: path, query: query, headers: headers))
    }

    private static func isTokenCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: true
        default: false
        }
    }
}
