import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting link policy")
struct MeetingLinkPolicyTests {
    private func allows(_ text: String) -> Bool {
        URL(string: text).map(MeetingLinkPolicy.allowsOpening) ?? false
    }

    @Test func webLinksOpen() {
        #expect(allows("https://example.com/path?q=1"))
        #expect(allows("http://example.com"))
        #expect(allows("HTTPS://Example.com"))
    }

    @Test func otherSchemesDoNot() {
        for link in [
            "file:///Users/someone/.ssh/id_rsa", "ssh://host", "tel:+15551234", "mailto:a@b.com",
            "x-apple.systempreferences:com.apple.preference.security", "vnc://host", "javascript:alert(1)",
            "slack://open", "zoommtg://zoom.us/join?confno=1", "data:text/html,hello"
        ] {
            #expect(!allows(link), "\(link) must not open")
        }
    }

    @Test func aLinkWithNoSchemeOrNoHostDoesNot() {
        #expect(!allows("example.com"))
        #expect(!allows("/relative/path"))
        #expect(!allows("https:///no-host"))
    }
}
