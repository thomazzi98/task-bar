import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: replies and event framing")
struct RemoteResponseTests {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    private func split(_ data: Data) -> (head: [String], body: String) {
        let whole = text(data)
        let parts = whole.components(separatedBy: "\r\n\r\n")
        return (parts[0].components(separatedBy: "\r\n"), parts.dropFirst().joined(separator: "\r\n\r\n"))
    }

    private func header(_ name: String, in head: [String]) -> String? {
        head.dropFirst().first { $0.lowercased().hasPrefix(name.lowercased() + ":") }
            .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
    }

    private var everyReply: [(String, Data)] {
        [
            ("page", RemoteResponse.page(nonce: "abc123")),
            ("not found", RemoteResponse.notFound()),
            ("method", RemoteResponse.methodNotAllowed()),
            ("busy", RemoteResponse.busy()),
            ("no content", RemoteResponse.noContent()),
            ("malformed", RemoteResponse.rejection(.malformed)),
            ("too long", RemoteResponse.rejection(.uriTooLong)),
            ("too large", RemoteResponse.rejection(.headTooLarge)),
            ("version", RemoteResponse.rejection(.unsupportedVersion)),
            ("body", RemoteResponse.rejection(.hasBody)),
            ("stream", RemoteResponse.eventStreamHead())
        ]
    }

    @Test func everyReplyCarriesTheProtectiveHeaders() {
        for (name, data) in everyReply {
            let head = split(data).head
            #expect(header("Cache-Control", in: head)?.hasPrefix("no-store") == true, "\(name)")
            #expect(header("X-Content-Type-Options", in: head) == "nosniff", "\(name)")
            #expect(header("Referrer-Policy", in: head) == "no-referrer", "\(name)")
            #expect(header("Content-Security-Policy", in: head)?.contains("default-src 'none'") == true, "\(name)")
            #expect(header("Content-Security-Policy", in: head)?.contains("frame-ancestors 'none'") == true, "\(name)")
            #expect(header("Connection", in: head) == "close", "\(name)")
            // Nothing says what software this is.
            #expect(header("Server", in: head) == nil, "\(name)")
            // And nothing opens it to another site.
            #expect(header("Access-Control-Allow-Origin", in: head) == nil, "\(name)")
        }
    }

    @Test func theLengthIsTheBodyForEveryReplyThatHasOne() {
        for (name, data) in everyReply where name != "stream" {
            let (head, body) = split(data)
            #expect(header("Content-Length", in: head) == String(body.utf8.count), "\(name)")
        }
        #expect(header("Content-Length", in: split(RemoteResponse.eventStreamHead()).head) == nil)
    }

    @Test func statusLinesSayWhatHappened() {
        #expect(split(RemoteResponse.page(nonce: "n")).head[0] == "HTTP/1.1 200 OK")
        #expect(split(RemoteResponse.notFound()).head[0] == "HTTP/1.1 404 Not Found")
        #expect(split(RemoteResponse.methodNotAllowed()).head[0] == "HTTP/1.1 405 Method Not Allowed")
        #expect(split(RemoteResponse.busy()).head[0] == "HTTP/1.1 503 Service Unavailable")
        #expect(split(RemoteResponse.noContent()).head[0] == "HTTP/1.1 204 No Content")
        #expect(split(RemoteResponse.rejection(.malformed)).head[0] == "HTTP/1.1 400 Bad Request")
        #expect(split(RemoteResponse.rejection(.uriTooLong)).head[0] == "HTTP/1.1 414 URI Too Long")
        #expect(split(RemoteResponse.rejection(.headTooLarge)).head[0] == "HTTP/1.1 431 Request Header Fields Too Large")
        #expect(split(RemoteResponse.rejection(.unsupportedVersion)).head[0] == "HTTP/1.1 505 HTTP Version Not Supported")
        #expect(header("Allow", in: split(RemoteResponse.methodNotAllowed()).head) == "GET")
        #expect(header("Retry-After", in: split(RemoteResponse.busy()).head) != nil)
    }

    @Test func thePageAllowsOnlyItsOwnNonceAndItsOwnServer() throws {
        let (head, body) = split(RemoteResponse.page(nonce: "abc123"))
        let policy = try #require(header("Content-Security-Policy", in: head))
        #expect(policy.contains("script-src 'nonce-abc123'"))
        #expect(policy.contains("style-src 'nonce-abc123'"))
        #expect(policy.contains("connect-src 'self'"))
        #expect(policy.contains("default-src 'none'"))
        #expect(!policy.contains("unsafe-inline"))
        #expect(!policy.contains("unsafe-eval"))
        #expect(!policy.contains("*"))
        #expect(header("Content-Type", in: head) == "text/html; charset=utf-8")
        #expect(body.contains("nonce=\"abc123\""))
    }

    @Test func eachPageGetsADifferentNonce() {
        let nonces = Set((0..<50).map { _ in RemoteResponse.nonce() })
        #expect(nonces.count == 50)
        #expect(nonces.allSatisfy { RemoteToken.isWellFormed($0) })
    }

    @Test func everyUnknownPathGetsTheSameBytes() {
        #expect(RemoteResponse.notFound() == RemoteResponse.notFound())
        #expect(!text(RemoteResponse.notFound()).contains("token"))
        #expect(!text(RemoteResponse.notFound()).contains("/k/"))
    }

    @Test func theStreamHeadIsAnEventStreamThatIsNeverCached() {
        let head = split(RemoteResponse.eventStreamHead()).head
        #expect(head[0] == "HTTP/1.1 200 OK")
        #expect(header("Content-Type", in: head)?.hasPrefix("text/event-stream") == true)
        #expect(header("Cache-Control", in: head)?.contains("no-store") == true)
    }

    @Test func theSameReplyIsTheSameBytes() {
        #expect(RemoteResponse.busy() == RemoteResponse.busy())
        #expect(RemoteResponse.eventStreamHead() == RemoteResponse.eventStreamHead())
    }

    // MARK: Event stream framing

    @Test func anEventIsANameADataLineAndABlankLine() {
        #expect(text(RemoteEventStream.frame(event: "answer", data: "{\"a\":1}")) == "event: answer\ndata: {\"a\":1}\n\n")
    }

    @Test func aLineBreakInTheDataDoesNotEndTheEvent() {
        let frame = text(RemoteEventStream.frame(event: "x", data: "one\ntwo\r\nthree\rfour"))
        #expect(frame == "event: x\ndata: one\ndata: two\ndata: three\ndata: four\n\n")
        // Exactly one blank line, at the end.
        #expect(frame.components(separatedBy: "\n\n").count == 2)
    }

    @Test func aLineBreakInTheNameCannotInjectAnotherField() {
        let frame = text(RemoteEventStream.frame(event: "x\ndata: forged", data: "{}"))
        #expect(frame == "event: xdata: forged\ndata: {}\n\n")
    }

    @Test func theStreamOpensWithTheRetryDelay() {
        #expect(text(RemoteEventStream.opening) == "retry: 3000\n\n")
    }
}
