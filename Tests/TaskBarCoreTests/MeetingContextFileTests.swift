import Foundation
import Testing
@testable import TaskBarCore

@Suite("Which attached files are sent whole")
struct MeetingContextFileTests {
    private typealias ContextFile = MeetingContext.ContextFile

    @Test func aSmallTextFileIsSentWhole() {
        #expect(ContextFile.isInlined(fileExtension: "md", bytes: 1_000))
        #expect(ContextFile.isInlined(fileExtension: "TXT", bytes: 16_000))
        for kind in ["markdown", "text", "csv", "json", "yml", "yaml", "log"] {
            #expect(ContextFile.isInlined(fileExtension: kind, bytes: 10))
        }
    }

    @Test func aFileOverTheLimitOrOfAnotherKindIsOnlyNamed() {
        #expect(!ContextFile.isInlined(fileExtension: "md", bytes: 16_001))
        #expect(!ContextFile.isInlined(fileExtension: "pdf", bytes: 100))
        #expect(!ContextFile.isInlined(fileExtension: "", bytes: 100))
    }

    @Test func readingAFileGivesItsTextOnlyWhenItIsSentWhole() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let notes = directory.url.appendingPathComponent("notes.md")
        let big = directory.url.appendingPathComponent("big.txt")
        let slides = directory.url.appendingPathComponent("slides.pdf")
        try Data("# Pricing\nSeats cost 12.".utf8).write(to: notes)
        try Data(String(repeating: "x", count: 16_001).utf8).write(to: big)
        try Data("%PDF".utf8).write(to: slides)

        #expect(ContextFile.reading(notes, relativePath: "context/notes.md", bytes: 25).inlineText == "# Pricing\nSeats cost 12.")
        #expect(ContextFile.reading(big, relativePath: "context/big.txt", bytes: 16_001).inlineText == nil)
        let named = ContextFile.reading(slides, relativePath: "context/slides.pdf", bytes: 4)
        #expect(named.inlineText == nil)
        #expect(named.relativePath == "context/slides.pdf")
        #expect(named.bytes == 4)
    }

    @Test func aFileThatCannotBeReadIsNamedInsteadOfFailing() {
        let missing = URL(fileURLWithPath: "/nonexistent/notes.md")
        #expect(ContextFile.reading(missing, relativePath: "context/notes.md", bytes: 10).inlineText == nil)
    }
}
