import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: reading a request")
struct RemoteRequestParserTests {
    private func parse(_ text: String) -> RemoteParseResult {
        var parser = RemoteRequestParser()
        return parser.feed(Array(text.utf8))
    }

    private func rejection(_ text: String) -> RemoteRejection? {
        if case .rejected(let reason) = parse(text) { return reason }
        return nil
    }

    private let get = "GET /k/abc HTTP/1.1\r\nHost: 192.168.0.12:51234\r\nAccept: text/html\r\n\r\n"

    @Test func readsAnOrdinaryRequest() throws {
        guard case .request(let request) = parse(get) else { Issue.record("not a request"); return }
        #expect(request.method == "GET")
        #expect(request.path == "/k/abc")
        #expect(request.query == nil)
        #expect(request.headers["host"] == "192.168.0.12:51234")
        #expect(request.headers["accept"] == "text/html")
    }

    @Test func aRequestInManySmallPiecesIsTheSameRequest() {
        var parser = RemoteRequestParser()
        var last = RemoteParseResult.needMore
        for byte in Array(get.utf8) {
            last = parser.feed([byte])
            if last != .needMore, byte != Array(get.utf8).last { Issue.record("answered before the head was complete") }
        }
        #expect(last == parse(get))
    }

    @Test func waitsUntilTheBlankLine() {
        #expect(parse("GET /k/abc HTTP/1.1\r\nHost: x\r\n") == .needMore)
        #expect(parse("") == .needMore)
        #expect(parse("GET /k/abc HTTP/1.1\r\nHost: x\r\n\r") == .needMore)
    }

    @Test func splitsTheQueryFromThePath() throws {
        guard case .request(let request) = parse("GET /k/abc/events?x=1&y=2 HTTP/1.1\r\n\r\n") else { Issue.record("not a request"); return }
        #expect(request.path == "/k/abc/events")
        #expect(request.query == "x=1&y=2")
    }

    @Test func namesAreLowerCasedAndRepeatedOnesAreJoined() throws {
        guard case .request(let request) = parse("GET / HTTP/1.1\r\nX-Thing: a\r\nx-thing:  b \r\n\r\n") else { Issue.record("not a request"); return }
        #expect(request.headers["x-thing"] == "a, b")
    }

    @Test func bytesAfterTheHeadAreIgnored() {
        #expect(parse(get + "GET /second HTTP/1.1\r\n\r\n") == parse(get))
    }

    @Test func anAnswerIsFinal() {
        var parser = RemoteRequestParser()
        let first = parser.feed(Array("NOT HTTP\r\n\r\n".utf8))
        #expect(first == .rejected(.malformed))
        #expect(parser.feed(Array(get.utf8)) == first)
    }

    // MARK: Limits

    @Test func aHeadThatNeverEndsIsTurnedAwayAtTheLimit() {
        var parser = RemoteRequestParser()
        var result = parser.feed(Array("GET /k/abc HTTP/1.1\r\n".utf8))
        #expect(result == .needMore)
        let filler = Array("X-Filler: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\r\n".utf8)
        var sent = 0
        while result == .needMore, sent < 200 {
            result = parser.feed(filler)
            sent += 1
        }
        #expect(result == .rejected(.headTooLarge))
        #expect(sent * filler.count < RemoteRequestParser.maxHeadBytes * 2)
    }

    @Test func aHeadThatEndsExactlyAtTheLimitIsReadAndOneByteMoreIsNot() {
        func header(_ index: Int, length: Int) -> String {
            let name = "H\(index): "
            return name + String(repeating: "a", count: length - name.utf8.count)
        }
        func head(lastLength: Int) -> String {
            let lines = ["GET / HTTP/1.1"] + (0..<19).map { header($0, length: 200) } + [header(19, length: lastLength)]
            return lines.joined(separator: "\r\n") + "\r\n\r\n"
        }
        let exact = head(lastLength: 238)
        #expect(exact.utf8.count == RemoteRequestParser.maxHeadBytes)
        if case .request = parse(exact) {} else { Issue.record("a head of exactly the limit was refused") }

        let over = head(lastLength: 239)
        #expect(over.utf8.count == RemoteRequestParser.maxHeadBytes + 1)
        #expect(rejection(over) == .headTooLarge)
    }

    @Test func tooManyHeadersAreTurnedAway() {
        let headers = (0...RemoteRequestParser.maxHeaders).map { "H\($0): v" }.joined(separator: "\r\n")
        #expect(rejection("GET / HTTP/1.1\r\n\(headers)\r\n\r\n") == .headTooLarge)
        let allowed = (0..<RemoteRequestParser.maxHeaders).map { "H\($0): v" }.joined(separator: "\r\n")
        #expect(rejection("GET / HTTP/1.1\r\n\(allowed)\r\n\r\n") == nil)
    }

    @Test func aLongHeaderLineIsTurnedAway() {
        let long = String(repeating: "a", count: RemoteRequestParser.maxLineBytes + 1)
        #expect(rejection("GET / HTTP/1.1\r\nX: \(long)\r\n\r\n") == .headTooLarge)
    }

    @Test func aLongTargetIsTurnedAway() {
        let long = "/" + String(repeating: "a", count: RemoteRequestParser.maxTargetBytes)
        #expect(rejection("GET \(long) HTTP/1.1\r\n\r\n") == .uriTooLong)
        #expect(rejection("GET /\(String(repeating: "a", count: RemoteRequestParser.maxLineBytes)) HTTP/1.1\r\n\r\n") == .uriTooLong)
    }

    // MARK: Hostile requests

    @Test func notHTTPIsMalformed() {
        #expect(rejection("hello\r\n\r\n") == .malformed)
        #expect(rejection("GET /k/abc\r\n\r\n") == .malformed)
        #expect(rejection("GET /k/abc HTTP/1.1 extra\r\n\r\n") == .malformed)
        #expect(rejection("GET  /k/abc HTTP/1.1\r\n\r\n") == .malformed)
        #expect(rejection("\r\n\r\n") == .malformed)
        #expect(rejection("get /k/abc HTTP/1.1\r\n\r\n") == .malformed)
    }

    @Test func versionsOtherThanOneDotOneAndOneDotZeroAreNamed() {
        #expect(rejection("GET / HTTP/2.0\r\n\r\n") == .unsupportedVersion)
        #expect(rejection("GET / HTTP/0.9\r\n\r\n") == .unsupportedVersion)
        #expect(rejection("GET / HTTP/1.0\r\n\r\n") == nil)
        #expect(rejection("GET / FTP/1.1\r\n\r\n") == .malformed)
    }

    @Test func targetsThatAreNotAPathAreMalformed() {
        #expect(rejection("GET * HTTP/1.1\r\n\r\n") == .malformed)
        #expect(rejection("GET http://example.com/ HTTP/1.1\r\n\r\n") == .malformed)
        #expect(rejection("CONNECT example.com:443 HTTP/1.1\r\n\r\n") == .malformed)
        #expect(rejection("GET /k/abc#fragment HTTP/1.1\r\n\r\n") == .malformed)
        #expect(rejection("GET k/abc HTTP/1.1\r\n\r\n") == .malformed)
    }

    @Test func binaryAndControlBytesEndItAtOnce() {
        var parser = RemoteRequestParser()
        // The first bytes of a TLS hello.
        #expect(parser.feed([0x16, 0x03, 0x01, 0x02, 0x00]) == .rejected(.malformed))
        #expect(rejection("GET /k/\u{0}abc HTTP/1.1\r\n\r\n") == .malformed)
        #expect(rejection("GET /k/abc HTTP/1.1\r\nX: caf\u{00E9}\r\n\r\n") == .malformed)
        #expect(rejection("GET /k/abc HTTP/1.1\r\nX: a\u{7F}b\r\n\r\n") == .malformed)
        #expect(rejection("GET /k/abc HTTP/1.1\r\nX: a\u{1B}[0m\r\n\r\n") == .malformed)
    }

    @Test func lineEndsAreCRLFAndNothingElse() {
        // Line feeds alone never end a head, so the request waits and runs out of time.
        #expect(parse("GET / HTTP/1.1\nHost: x\n\n") == .needMore)
        // A bare line feed in the middle of the head.
        #expect(rejection("GET / HTTP/1.1\r\nHost: x\nInjected: y\r\n\r\n") == .malformed)
        // A bare carriage return.
        #expect(rejection("GET / HTTP/1.1\r\nHost: x\rInjected: y\r\n\r\n") == .malformed)
    }

    @Test func aFoldedHeaderIsRefusedNotUnfolded() {
        #expect(rejection("GET / HTTP/1.1\r\nHost: x\r\n continued: y\r\n\r\n") == .malformed)
        #expect(rejection("GET / HTTP/1.1\r\nHost: x\r\n\tcontinued: y\r\n\r\n") == .malformed)
    }

    @Test func headerNamesFollowTheRules() {
        #expect(rejection("GET / HTTP/1.1\r\nHost : x\r\n\r\n") == .malformed)
        #expect(rejection("GET / HTTP/1.1\r\n: x\r\n\r\n") == .malformed)
        #expect(rejection("GET / HTTP/1.1\r\nNoColonHere\r\n\r\n") == .malformed)
        #expect(rejection("GET / HTTP/1.1\r\nBad Name: x\r\n\r\n") == .malformed)
        #expect(rejection("GET / HTTP/1.1\r\nX-Fine_Name.1: x\r\n\r\n") == nil)
    }

    @Test func aBodyIsRefused() {
        #expect(rejection("GET / HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello") == .hasBody)
        #expect(rejection("GET / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") == .hasBody)
        #expect(rejection("GET / HTTP/1.1\r\nContent-Length: nonsense\r\n\r\n") == .hasBody)
        #expect(rejection("GET / HTTP/1.1\r\nContent-Length: 0\r\n\r\n") == nil)
    }

    @Test func aThousandSlowStartsNeverGrowPastTheLimit() {
        // A thousand clients that each send a byte of a head that never ends: every one of them
        // holds at most one parser, and none of the parsers holds more than the limit.
        var parsers = Array(repeating: RemoteRequestParser(), count: 1000)
        for index in parsers.indices { _ = parsers[index].feed(Array("GET ".utf8)) }
        for round in 0..<8 {
            for index in parsers.indices {
                let result = parsers[index].feed(Array(repeating: UInt8(ascii: "a"), count: 600 + round))
                if round < 6 { #expect(result == .needMore) }
            }
        }
        for index in parsers.indices { #expect(parsers[index].feed([UInt8(ascii: "a")]) == .rejected(.headTooLarge)) }
    }
}
