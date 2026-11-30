import Foundation

/// The bytes of the server's replies. Every one is `Connection: close` and carries the same
/// protective headers, so nothing the server sends can be cached, framed, sniffed or followed.
public enum RemoteResponse {
    /// A fresh value for the page's `nonce`, which its Content-Security-Policy allows scripts and
    /// styles to carry. Different on every response.
    public static func nonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return nonce(using: &generator)
    }

    public static func nonce(using generator: inout some RandomNumberGenerator) -> String {
        RemoteToken.generate(using: &generator)
    }

    public static func page(nonce: String) -> Data {
        let body = Data(RemotePage.html(nonce: nonce).utf8)
        // The page's own policy: scripts and styles only with this response's nonce, connections
        // only back to this server, nothing else loaded from anywhere, and no framing.
        let policy = "default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'nonce-\(nonce)'; "
            + "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        return response(status: 200, headers: ["Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": policy], body: body)
    }

    /// The reply to every path that is not this meeting's: the same bytes whatever was asked for.
    public static func notFound() -> Data {
        plain(status: 404, text: "Not found\n")
    }

    public static func methodNotAllowed() -> Data {
        response(status: 405, headers: ["Allow": "GET", "Content-Type": "text/plain; charset=utf-8"], body: Data("Method not allowed\n".utf8))
    }

    /// Four people are already reading, which is as many as the view serves.
    public static func busy() -> Data {
        response(status: 503, headers: ["Retry-After": "5", "Content-Type": "text/plain; charset=utf-8"], body: Data("Too many readers\n".utf8))
    }

    public static func noContent() -> Data {
        response(status: 204, headers: [:], body: Data())
    }

    public static func rejection(_ rejection: RemoteRejection) -> Data {
        switch rejection {
        case .malformed, .hasBody: plain(status: 400, text: "Bad request\n")
        case .uriTooLong: plain(status: 414, text: "URI too long\n")
        case .headTooLarge: plain(status: 431, text: "Request header fields too large\n")
        case .unsupportedVersion: plain(status: 505, text: "HTTP version not supported\n")
        }
    }

    /// The head of the event stream. The body follows for as long as the connection lives, and ends
    /// when it closes, so there is no length and no chunking.
    public static func eventStreamHead() -> Data {
        var headers = baseHeaders(["Content-Type": "text/event-stream; charset=utf-8"])
        headers["Cache-Control"] = "no-store, no-transform"
        return head(status: 200, headers: headers, contentLength: nil)
    }

    // MARK: Framing

    private static let reasons: [Int: String] = [
        200: "OK", 204: "No Content", 400: "Bad Request", 404: "Not Found", 405: "Method Not Allowed",
        414: "URI Too Long", 431: "Request Header Fields Too Large", 503: "Service Unavailable",
        505: "HTTP Version Not Supported"
    ]

    private static func plain(status: Int, text: String) -> Data {
        response(status: status, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(text.utf8))
    }

    /// Everything every reply carries, and what a reply that is not the page says about what it may load.
    private static func baseHeaders(_ extra: [String: String]) -> [String: String] {
        var headers = [
            "Cache-Control": "no-store",
            "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
            "X-Content-Type-Options": "nosniff",
            "Referrer-Policy": "no-referrer",
            "Cross-Origin-Resource-Policy": "same-origin",
            "X-Frame-Options": "DENY",
            "Connection": "close"
        ]
        headers.merge(extra) { _, new in new }
        return headers
    }

    private static func response(status: Int, headers: [String: String], body: Data) -> Data {
        // The page passes only its own policy; the rest of the protective headers are added here.
        var all = baseHeaders([:])
        all.merge(headers) { _, new in new }
        return head(status: status, headers: all, contentLength: body.count) + body
    }

    private static func head(status: Int, headers: [String: String], contentLength: Int?) -> Data {
        var lines = ["HTTP/1.1 \(status) \(reasons[status] ?? "Status")"]
        // Sorted, so the same reply is the same bytes every time.
        for name in headers.keys.sorted() { lines.append("\(name): \(headers[name] ?? "")") }
        if let contentLength { lines.append("Content-Length: \(contentLength)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}

/// The framing of Server-Sent Events.
public enum RemoteEventStream {
    /// How long the browser waits before it reconnects on its own, in milliseconds.
    public static let retryMilliseconds = 3000

    /// The first bytes of a stream after its head.
    public static let opening = Data("retry: \(retryMilliseconds)\n\n".utf8)

    /// One event. A line break inside the data would end it early, so the data is split into a
    /// `data:` line for each line it has (the page joins them with a line feed again).
    public static func frame(event: String, data: String) -> Data {
        var text = "event: \(event.filter { $0 != "\n" && $0 != "\r" })\n"
        let lines = data.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        for line in lines { text += "data: \(line)\n" }
        text += "\n"
        return Data(text.utf8)
    }
}
