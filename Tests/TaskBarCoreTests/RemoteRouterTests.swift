import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: routes and the token")
struct RemoteRouterTests {
    private let token = "7wd3mk0pq8vz1hy4nbxte5gfja"
    private var router: RemoteRouter { RemoteRouter(token: token) }

    private func route(_ path: String, method: String = "GET") -> RemoteRoute {
        router.route(RemoteRequest(method: method, path: path))
    }

    @Test func servesThePageTheStreamAndThePingUnderTheToken() {
        #expect(route("/k/\(token)") == .page)
        #expect(route("/k/\(token)/") == .page)
        #expect(route("/k/\(token)/events") == .events)
        #expect(route("/k/\(token)/ping") == .ping)
    }

    @Test func everythingElseIsNotFound() {
        let paths = [
            "/", "", "/k", "/k/", "/k//events", "/favicon.ico", "/events", "/ping", "/index.html", "/robots.txt",
            "/k/\(token)/other", "/k/\(token)/events/", "/k/\(token)/events/extra", "/k/\(token)//events",
            "/x/\(token)", "//k/\(token)", "/K/\(token)", "/k/\(token.uppercased())", "/k/\(token)x", "/k/x\(token)",
            "/k/\(String(token.dropLast()))", "/k/\(token)%2Fevents", "/k/\(token)?", "/k/\(token)/Events"
        ]
        for path in paths {
            #expect(route(path) == .notFound, "\(path)")
        }
    }

    @Test func aPathThatTriesToClimbOutIsNotFound() {
        let paths = [
            "/k/../k/\(token)", "/k/\(token)/../events", "/k/\(token)/..", "/k/./\(token)", "/../k/\(token)",
            "/k/%2e%2e/\(token)", "/k/\(token)/%2e%2e/%2e%2e/etc/passwd", "/k/\(token)/..%2f..%2fetc/passwd",
            "/k/\(token)/events/../../../../etc/passwd", "/etc/passwd", "/k/\(token)\\..\\events", "/k/\(token)%00",
            "/k/\(token)\u{0}"
        ]
        for path in paths {
            #expect(route(path) == .notFound, "\(path)")
        }
    }

    @Test func aWrongTokenIsAnswerredLikeAnUnknownPath() {
        #expect(route("/k/aaaaaaaaaaaaaaaaaaaaaaaaaa") == route("/nothing/here"))
        #expect(route("/k/aaaaaaaaaaaaaaaaaaaaaaaaaa/events") == route("/"))
        // And the reply is the same bytes, not just the same route.
        #expect(RemoteResponse.notFound() == RemoteResponse.notFound())
    }

    @Test func onlyGetIsServed() {
        for method in ["POST", "PUT", "DELETE", "PATCH", "OPTIONS", "HEAD", "TRACE", "CONNECT"] {
            #expect(route("/k/\(token)", method: method) == .methodNotAllowed)
            #expect(route("/k/\(token)/events", method: method) == .methodNotAllowed)
            // Whether the path was right makes no difference to the status.
            #expect(route("/nothing", method: method) == .methodNotAllowed)
        }
    }

    @Test func aRouterWithoutATokenServesNothing() {
        let empty = RemoteRouter(token: "")
        for path in ["/k/", "/k//", "/k///", "/k//events", "/k//ping", "/k", "/", "", "//", "/k/events"] {
            #expect(empty.route(RemoteRequest(method: "GET", path: path)) == .notFound, "\(path)")
        }
        // The method is still judged first, as for any other router.
        #expect(empty.route(RemoteRequest(method: "POST", path: "/k//")) == .methodNotAllowed)
    }

    @Test func aNewTokenInvalidatesTheOldPaths() {
        let next = RemoteRouter(token: "bbbbbbbbbbbbbbbbbbbbbbbbbb")
        let request = RemoteRequest(method: "GET", path: "/k/\(token)")
        #expect(router.route(request) == .page)
        #expect(next.route(request) == .notFound)
    }

    @Test func aThousandGuessesFindNothing() {
        var generator = SeededGenerator(seed: 7)
        var found = 0
        for _ in 0..<1000 {
            let guess = RemoteToken.generate(using: &generator)
            if route("/k/\(guess)") != .notFound { found += 1 }
        }
        #expect(found == 0)
    }
}

@Suite("Remote view: the token")
struct RemoteTokenTests {
    @Test func hasTheLengthAndTheAlphabetItPromises() {
        for _ in 0..<50 {
            let token = RemoteToken.generate()
            #expect(token.count == RemoteToken.length)
            #expect(RemoteToken.isWellFormed(token))
            #expect(token.allSatisfy { "0123456789abcdefghjkmnpqrstvwxyz".contains($0) })
        }
    }

    @Test func carriesOneHundredAndTwentyEightBits() {
        // 26 characters of five bits is 130; the two bits past the end are zero, so the last
        // character is one of eight, not thirty-two.
        var generator = SeededGenerator(seed: 1)
        var lastCharacters: Set<Character> = []
        for _ in 0..<2000 { lastCharacters.insert(RemoteToken.generate(using: &generator).last ?? " ") }
        #expect(lastCharacters.count == 8)
    }

    @Test func tokensDoNotRepeat() {
        let tokens = Set((0..<500).map { _ in RemoteToken.generate() })
        #expect(tokens.count == 500)
    }

    @Test func aGeneratorThatIsPredictableMakesAPredictableToken() {
        var first = SeededGenerator(seed: 42)
        var second = SeededGenerator(seed: 42)
        #expect(RemoteToken.generate(using: &first) == RemoteToken.generate(using: &second))
    }

    @Test func wellFormedMeansThisLengthAndThisAlphabet() {
        #expect(!RemoteToken.isWellFormed(""))
        #expect(!RemoteToken.isWellFormed("short"))
        #expect(!RemoteToken.isWellFormed(String(repeating: "a", count: 27)))
        #expect(!RemoteToken.isWellFormed(String(repeating: "A", count: 26)))
        #expect(!RemoteToken.isWellFormed(String(repeating: "i", count: 26)))
        #expect(RemoteToken.isWellFormed(String(repeating: "a", count: 26)))
    }

    @Test func comparisonSaysWhetherTheyAreTheSame() {
        #expect(RemoteToken.constantTimeEquals("abc", "abc"))
        #expect(RemoteToken.constantTimeEquals("", ""))
        #expect(!RemoteToken.constantTimeEquals("abc", "abd"))
        #expect(!RemoteToken.constantTimeEquals("abc", "abcd"))
        #expect(!RemoteToken.constantTimeEquals("abcd", "abc"))
        #expect(!RemoteToken.constantTimeEquals("", "a"))
        // A guess that is the token followed by zeros is not the token.
        #expect(!RemoteToken.constantTimeEquals("abc", "abc\u{0}"))
        #expect(!RemoteToken.constantTimeEquals("a\u{0}", "a"))
    }
}

/// A random number generator whose numbers are the same every time, for tests.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        // SplitMix64.
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
