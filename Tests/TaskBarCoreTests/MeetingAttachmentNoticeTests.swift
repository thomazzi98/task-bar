import Foundation
import Testing
@testable import TaskBarCore

@Suite("Attachment notice")
struct AttachmentNoticeTests {
    @Test func nothingFailedMeansNoNotice() {
        #expect(AttachmentNotice.message(failed: []) == nil)
        #expect(AttachmentNotice.message(failed: ["  ", ""]) == nil)
    }

    @Test func oneFileIsNamed() {
        #expect(AttachmentNotice.message(failed: ["Acme pricing.pdf"]) == "Could not add Acme pricing.pdf.")
    }

    @Test func twoFilesAreBothNamed() {
        #expect(AttachmentNotice.message(failed: ["a.pdf", "b.md"]) == "Could not add a.pdf and b.md.")
    }

    @Test func manyFilesAreCountedAfterThree() {
        #expect(AttachmentNotice.message(failed: ["a", "b", "c"]) == "Could not add 3 files: a, b, c.")
        #expect(AttachmentNotice.message(failed: ["a", "b", "c", "d", "e"]) == "Could not add 5 files: a, b, c and 2 more.")
    }
}
