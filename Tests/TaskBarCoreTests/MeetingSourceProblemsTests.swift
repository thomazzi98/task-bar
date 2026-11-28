import Foundation
import Testing
@testable import TaskBarCore

@Suite("Source problems")
struct SourceProblemsTests {
    @Test func nothingWrongMeansNoNotice() {
        let problems = SourceProblems()
        #expect(problems.isEmpty)
        #expect(problems.notice() == nil)
    }

    @Test func aProblemNamesTheSourceAndNotThePerson() {
        var problems = SourceProblems()
        problems.set("No audio is arriving from the Mac's output.", for: .them)
        #expect(problems.notice() == "Mac audio: No audio is arriving from the Mac's output.")
        var microphone = SourceProblems()
        microphone.set("The microphone keeps reconfiguring.", for: .me)
        #expect(microphone.notice() == "Microphone: The microphone keeps reconfiguring.")
    }

    @Test func bothSidesAreListedWithTheUsersOwnFirst() {
        var problems = SourceProblems()
        problems.set("Speech recognition could not start.", for: .them)
        problems.set("The microphone keeps reconfiguring.", for: .me)
        #expect(problems.notice() == "Microphone: The microphone keeps reconfiguring.\nMac audio: Speech recognition could not start.")
    }

    @Test func aBlankOrNilReasonClearsTheProblem() {
        var problems = SourceProblems()
        problems.set("Gave up.", for: .me)
        problems.set("  \n", for: .me)
        #expect(problems.isEmpty)
        problems.set("Gave up.", for: .them)
        problems.set(nil, for: .them)
        #expect(problems.isEmpty)
    }

    @Test func fillingTakesOtherSidesProblemsOnlyWhereThereIsNone() {
        var reported = SourceProblems()
        reported.set("Reported", for: .me)
        var own = SourceProblems()
        own.set("Own", for: .me)
        own.set("Would not start", for: .them)
        let merged = reported.filling(from: own)
        #expect(merged.reasons[.me] == "Reported")
        #expect(merged.reasons[.them] == "Would not start")
    }
}
