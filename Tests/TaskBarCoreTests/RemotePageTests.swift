import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: the page")
struct RemotePageTests {
    private let page = RemotePage.html(nonce: "n0nce")

    private func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private var script: String {
        let parts = page.components(separatedBy: "<script nonce=\"n0nce\">")
        return parts.count > 1 ? parts[1].components(separatedBy: "</script>")[0] : ""
    }

    @Test func isOneSelfContainedDocumentOfAReasonableSize() {
        #expect(page.hasPrefix("<!doctype html>"))
        #expect(page.hasSuffix("</html>"))
        #expect(page.utf8.count < 16 * 1024)
        #expect(page.utf8.count > 2 * 1024)
    }

    @Test func everyScriptAndStyleCarriesTheNonceAndNothingElseDoes() {
        #expect(matches("<script[^>]*>", in: page) == ["<script nonce=\"n0nce\">"])
        #expect(matches("<style[^>]*>", in: page) == ["<style nonce=\"n0nce\">"])
        #expect(!page.contains("{{nonce}}"))
        #expect(!page.contains("src="))
    }

    @Test func loadsNothingFromAnywhere() {
        #expect(!page.contains("http://"))
        #expect(!page.contains("https://"))
        #expect(!page.contains("//cdn"))
        #expect(matches("@import|url\\(", in: page).isEmpty)
        #expect(matches("<(link|img|iframe|object|embed|form|base|audio|video)\\b", in: page).isEmpty)
        #expect(!script.contains("XMLHttpRequest"))
        #expect(!script.contains("importScripts"))
    }

    @Test func putsTextOnThePageAsTextAndNeverAsMarkup() {
        for forbidden in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function", "setAttribute('style'", "createContextualFragment"] {
            #expect(!script.contains(forbidden), "\(forbidden)")
        }
        #expect(script.contains("textContent"))
    }

    @Test func hasNoInlineHandlersAndNoInlineStyles() {
        // Both are blocked by the policy, and would be the way in if the policy ever relaxed.
        #expect(matches("\\son[a-z]+\\s*=", in: page.replacingOccurrences(of: script, with: "")).isEmpty)
        #expect(!page.replacingOccurrences(of: script, with: "").contains("style=\""))
        #expect(!page.contains("javascript:"))
    }

    @Test func handlesEveryEventTheServerCanSend() {
        for event in ["snapshot", "answer", "delta", "ended", "ping"] {
            #expect(script.contains("handle('\(event)'"), "\(event)")
        }
        // The names are the ones the events carry.
        let names = Set([RemoteEvent.snapshot([]), .answer(RemoteAnswer(id: "a", kind: "k")), .delta(id: "a", from: 0, text: ""), .ended(.failed), .ping].map(\.name))
        #expect(names == ["snapshot", "answer", "delta", "ended", "ping"])
    }

    @Test func readsTheFieldsTheAnswersCarry() throws {
        let answer = RemoteAnswer(id: "a", kind: "Say next", isSpoken: true, asked: "q", at: "1:00", text: "t", state: .failed, activity: "a", failure: "f", notice: "n")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(RemoteEvent.answer(answer).json.utf8)) as? [String: Any])
        for key in json.keys {
            #expect(script.contains(".\(key)"), "the page never reads \(key)")
        }
    }

    @Test func reachesTheServerOnlyThroughItsOwnAddress() {
        #expect(script.contains("location.pathname"))
        #expect(script.contains("base + '/events'"))
        #expect(script.contains("base + '/ping'"))
        #expect(!script.contains("location.href"))
        #expect(!script.contains("document.cookie"))
        #expect(!script.contains("localStorage"))
    }

    @Test func triesAgainByItselfAndSaysWhenTheLinkIsGone() {
        #expect(script.contains("setTimeout(connect"))
        #expect(script.contains("r.status === 404"))
        #expect(script.contains("visibilitychange"))
        #expect(script.contains("wakeLock"))
        // Honest about a browser that will not keep the screen awake.
        #expect(script.contains("will not keep the screen awake"))
    }

    @Test func isDarkByDefaultAndShowsNoRed() {
        #expect(page.contains("<html lang=\"en\" class=\"dark"))
        #expect(!page.lowercased().contains("red"))
        for colour in matches("#[0-9a-fA-F]{6}\\b", in: page) {
            let hex = colour.dropFirst()
            let red = Int(hex.prefix(2), radix: 16) ?? 0
            let green = Int(hex.dropFirst(2).prefix(2), radix: 16) ?? 0
            let blue = Int(hex.dropFirst(4).prefix(2), radix: 16) ?? 0
            // Red would have to beat both of the others by a wide margin.
            #expect(!(red > 180 && red > green + 70 && red > blue + 70), "\(colour)")
        }
    }

    @Test func theNonceIsTheOnlyThingThatChangesBetweenPages() {
        #expect(RemotePage.html(nonce: "a").replacingOccurrences(of: "\"a\"", with: "\"b\"") == RemotePage.html(nonce: "b"))
    }
}
