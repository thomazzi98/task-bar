import AppKit
import Foundation
import TaskBarCore
import WebKit

/// Loads the remote view's page in a web view of this process, the way a phone's browser would, and
/// checks what it shows: that the answers stream in, that markup in an answer is shown as text, that
/// the page never breaks its own Content-Security-Policy, and what it looks like (pictures are written
/// into the folder). Run by `--meeting-remote-serve --browser-check <folder>`, which is serving the
/// scripted meeting this reads.
///
/// The window is placed where no display is, so nothing appears on the person's screen.
@MainActor
final class MeetingRemoteBrowserCheck: NSObject, WKNavigationDelegate {
    private let url: String
    private let output: URL
    /// Why the run is about to end the page's stream, when it was asked to: the page must then say so.
    private let expectedEnd: RemoteEndReason?
    private let note: (String) -> Void
    private let check: (String, Bool) -> Void
    private var webView: WKWebView!
    private var window: NSWindow!
    private var loaded: CheckedContinuation<Void, Error>?

    private static let size = CGSize(width: 390, height: 780)

    /// Runs in the page before anything of its own: collects what a phone would show nobody, so the
    /// check can look at it afterwards. Policy violations are what the page's CSP refused.
    private static let spy = """
    window.__violations = [];
    window.__alerts = 0;
    window.__errors = [];
    document.addEventListener('securitypolicyviolation', function (e) { window.__violations.push(e.violatedDirective + ' ' + e.blockedURI); });
    window.addEventListener('error', function (e) { window.__errors.push(String(e.message)); });
    window.alert = function () { window.__alerts++; };
    """

    init(
        url: String, output: URL, expectedEnd: RemoteEndReason?,
        note: @escaping (String) -> Void, check: @escaping (String, Bool) -> Void
    ) {
        self.url = url
        self.output = output
        self.expectedEnd = expectedEnd
        self.note = note
        self.check = check
    }

    func run() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: Self.spy, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: configuration)
        webView.navigationDelegate = self
        webView.appearance = NSAppearance(named: .darkAqua)
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: Self.size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        note("browser: loading the page")
        try await load()
        check("browser: the page loaded", true)
        try await waitFor("the page to connect", "document.getElementById('status').textContent === 'Live'", timeout: 15)
        check("browser: the page says it is live", true)

        // What the browser says about itself, which decides what the page can do.
        let secure = try await evaluate("window.isSecureContext") as? Bool
        let hasWakeLock = try await evaluate("'wakeLock' in navigator") as? Bool
        let footVisible = try await evaluate("!document.getElementById('foot').hidden") as? Bool
        note("browser: secure context \(secure.map { "\($0)" } ?? "?"), navigator.wakeLock \(hasWakeLock.map { "\($0)" } ?? "?")")
        check("browser: a plain http link is not a secure context, as the README says", secure == false)
        check("browser: the page says plainly when the screen cannot be kept awake", footVisible == !(hasWakeLock ?? false))

        // The whole scripted meeting streams in; the last answer is the one that is stopped.
        try await waitFor(
            "the last answer",
            "document.getElementById('pos').textContent === '5 of 5' && document.getElementById('note').textContent.indexOf('Stopped') === 0",
            timeout: 60
        )
        check("browser: the five answers arrived and the last shows it was stopped", true)
        try await snapshot("1-latest-stopped")

        // Back to the first, which holds the words that look like markup.
        for _ in 0..<4 { try await click("prev") }
        let kind = try await text("kind")
        let head = try await text("head")
        let rest = try await text("rest")
        note("browser: first answer is \(kind): \(head.prefix(40))")
        check("browser: the pager walks back to the first answer", kind == "Answer" && head.hasPrefix("Yes: 15 December works."))
        check("browser: an answer to say is set apart", try await evaluate("document.getElementById('card').className.indexOf('say') >= 0") as? Bool == true)
        check("browser: markup in the answer is on the page as text", rest.contains("<script>alert('x')</script>") && rest.contains("<img src=x onerror=alert(1)>"))
        check("browser: and it made no element", try await evaluate("document.querySelectorAll('img').length") as? Int == 0)
        check("browser: the page's own script is the only one", try await evaluate("document.scripts.length") as? Int == 1)
        check("browser: a list keeps its bullets", rest.contains("\u{2022} the freeze window ends on the 14th"))
        try await snapshot("2-answer-with-markup")

        try await click("next")
        check("browser: Say next is the second answer", try await text("kind") == "Say next")
        try await snapshot("3-say-next")
        try await click("next")
        check("browser: the recap keeps its emoji", try await text("rest").contains("\u{1F44D}"))
        try await snapshot("4-recap")
        try await click("next")
        check("browser: a failed answer says why, and the page does not show a blank", try await text("note").contains("could not explain"))
        try await snapshot("5-failed")

        try await click("latest")
        check("browser: Latest goes back to the newest answer", try await text("pos") == "5 of 5")

        // Look and feel: light, and large.
        for _ in 0..<4 { try await click("prev") }
        try await click("theme")
        try await snapshot("6-answer-light")
        try await click("theme")
        for _ in 0..<2 { try await click("larger") }
        try await snapshot("7-answer-larger")
        for _ in 0..<2 { try await click("smaller") }

        let violations = try await evaluate("window.__violations.join(' | ')") as? String ?? ""
        let errors = try await evaluate("window.__errors.join(' | ')") as? String ?? ""
        if !violations.isEmpty { note("browser: policy violations: \(violations)") }
        if !errors.isEmpty { note("browser: script errors: \(errors)") }
        check("browser: the page broke none of its own Content-Security-Policy", violations.isEmpty)
        check("browser: no script error", errors.isEmpty)
        check("browser: nothing in the answers ran as script", try await evaluate("window.__alerts") as? Int == 0)

        note("browser: status \"\(try await text("status"))\"")
        try await snapshot("8-before-the-end")

        // A meeting that ends, a new link, a Mac that sleeps or a person who turns it off: the page
        // says so and stops. Only waited for when the run was asked to do one of them.
        if let expectedEnd {
            let message = expectedEnd.message
            try await waitFor(
                "the page to say the stream ended",
                "document.getElementById('status').textContent === \(Self.literal(message))",
                timeout: 90
            )
            check("browser: when the Mac ends the stream the page says why (\"\(message)\")", true)
            try await snapshot("9-ended")
            // It does not try again: the link, or the meeting, is not what it was.
            try await Task.sleep(for: .seconds(4))
            check("browser: and it stays that way", try await text("status") == message)
        }
    }

    /// `text` as a JavaScript string literal.
    private static func literal(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }

    // MARK: Web view helpers

    private func load() async throws {
        guard let address = URL(string: url) else { throw MeetingRemoteError("the link is not a URL: \(url)") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loaded = continuation
            webView.load(URLRequest(url: address, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            loaded?.resume()
            loaded = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated {
            loaded?.resume(throwing: error)
            loaded = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated {
            loaded?.resume(throwing: error)
            loaded = nil
        }
    }

    private func evaluate(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script)
    }

    private func text(_ id: String) async throws -> String {
        try await evaluate("document.getElementById('\(id)').textContent") as? String ?? ""
    }

    private func click(_ id: String) async throws {
        _ = try await evaluate("document.getElementById('\(id)').click()")
        try await Task.sleep(for: .milliseconds(120))
    }

    private func waitFor(_ what: String, _ condition: String, timeout: TimeInterval) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if try await evaluate(condition) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        let status = (try? await text("status")) ?? "?"
        throw MeetingRemoteError("timed out waiting for \(what) (the page says \"\(status)\")")
    }

    private func snapshot(_ name: String) async throws {
        // Let a streamed change reach the screen first.
        try await Task.sleep(for: .milliseconds(250))
        let image = try await webView.takeSnapshot(configuration: WKSnapshotConfiguration())
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:])
        else { throw MeetingRemoteError("could not make a picture of the page") }
        let file = output.appendingPathComponent("page-\(name).png")
        try png.write(to: file, options: .atomic)
        note("browser: wrote \(file.lastPathComponent) (\(Int(image.size.width)) x \(Int(image.size.height)) points)")
    }
}
