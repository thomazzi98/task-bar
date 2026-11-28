import Foundation
import Testing
@testable import TaskBarCore

@Suite("Source problems")
struct SourceProblemsTests {
    @Test func nothingWrongMeansNoNotice() {
        let problems = SourceProblems()
        #expect(problems.isEmpty)
        #expect(problems.notice(names: SpeakerNames()) == nil)
    }

    @Test func aProblemNamesTheSideItBelongsTo() {
        var problems = SourceProblems()
        problems.set("No audio is arriving from the Mac's output.", for: .them)
        #expect(problems.notice(names: SpeakerNames(me: "Me", them: "Ana")) == "Ana: No audio is arriving from the Mac's output.")
    }

    @Test func bothSidesAreListedWithTheUsersOwnFirst() {
        var problems = SourceProblems()
        problems.set("Speech recognition could not start.", for: .them)
        problems.set("The microphone keeps reconfiguring.", for: .me)
        #expect(problems.notice(names: SpeakerNames()) == "Me: The microphone keeps reconfiguring.\nThem: Speech recognition could not start.")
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
