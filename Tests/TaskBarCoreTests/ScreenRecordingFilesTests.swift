import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: file names")
struct ScreenRecordingFilesTests {
    private let utc = TimeZone(identifier: "UTC") ?? .current

    /// 2026-11-28 14:30:45 UTC.
    private var afternoon: Date {
        Date(timeIntervalSince1970: 1_795_876_245)
    }

    @Test func theBaseNameIsTheMinuteItStartedThenWhatItShows() {
        #expect(ScreenRecordingFileNames.baseName(startedAt: afternoon, name: "Safari", timeZone: utc) == "2026-11-28 1430 Safari")
    }

    @Test func theTimeIsReadInTheZoneOfThePersonNotOfTheServer() throws {
        let saoPaulo = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        // Three hours behind UTC in November.
        #expect(ScreenRecordingFileNames.baseName(startedAt: afternoon, name: "Safari", timeZone: saoPaulo) == "2026-11-28 1130 Safari")
    }

    @Test func theTimeUsesTwentyFourHours() {
        let late = Date(timeIntervalSince1970: 1_795_876_245 + 9 * 3_600)
        #expect(ScreenRecordingFileNames.baseName(startedAt: late, name: "Mail", timeZone: utc) == "2026-11-28 2330 Mail")
    }

    @Test func separatorsAndForbiddenCharactersAreTakenOutOfTheName() {
        #expect(ScreenRecordingFileNames.safeComponent("a/b\\c:d*e?f\"g<h>i|j") == "a b c d e f g h i j")
    }

    @Test func controlCharactersAndNewlinesBecomeSpaces() {
        #expect(ScreenRecordingFileNames.safeComponent("one\ntwo\tthree\u{0007}four") == "one two three four")
    }

    @Test func aLeadingDotWouldHideTheFileSoItGoes() {
        #expect(ScreenRecordingFileNames.safeComponent("...hidden") == "hidden")
        #expect(ScreenRecordingFileNames.safeComponent(".") == ScreenRecordingFileNames.fallbackName)
    }

    @Test func trailingDotsAndSpacesGo() {
        #expect(ScreenRecordingFileNames.safeComponent("Notes. . ") == "Notes")
    }

    @Test func runsOfSpacesAreCollapsed() {
        #expect(ScreenRecordingFileNames.safeComponent("  Google    Chrome  ") == "Google Chrome")
    }

    @Test func aNameWithNothingLeftIsCalledRecording() {
        #expect(ScreenRecordingFileNames.safeComponent("") == "Recording")
        #expect(ScreenRecordingFileNames.safeComponent("///:::") == "Recording")
        #expect(ScreenRecordingFileNames.safeComponent("   ") == "Recording")
    }

    @Test func accentsAndOtherScriptsSurvive() {
        #expect(ScreenRecordingFileNames.safeComponent("Reunião de produção") == "Reunião de produção")
        #expect(ScreenRecordingFileNames.safeComponent("会议") == "会议")
    }

    @Test func aLongNameIsCutByCharactersAndNotInTheMiddleOfOne() {
        let name = String(repeating: "é", count: 200)
        let safe = ScreenRecordingFileNames.safeComponent(name)
        #expect(safe.count == ScreenRecordingFileNames.maximumNameLength)
        #expect(safe.allSatisfy { $0 == "é" })
    }

    @Test func aCutNameDoesNotEndInASpaceOrADot() {
        let name = String(repeating: "a", count: ScreenRecordingFileNames.maximumNameLength - 1) + " tail"
        let safe = ScreenRecordingFileNames.safeComponent(name)
        #expect(!safe.hasSuffix(" "))
    }

    // MARK: Collisions

    @Test func aFreeNameIsTakenAsItIs() {
        let name = ScreenRecordingFileNames.finalName(base: "2026-11-28 1430 Safari") { _ in false }
        #expect(name == "2026-11-28 1430 Safari.mp4")
    }

    @Test func aNameThatIsTakenGetsANumber() {
        let taken: Set<String> = ["2026-11-28 1430 Safari.mp4"]
        let name = ScreenRecordingFileNames.finalName(base: "2026-11-28 1430 Safari") { taken.contains($0) }
        #expect(name == "2026-11-28 1430 Safari 2.mp4")
    }

    @Test func theNumberGoesUpUntilAFreeNameIsFound() {
        let taken: Set<String> = ["x.mp4", "x 2.mp4", "x 3.mp4"]
        #expect(ScreenRecordingFileNames.finalName(base: "x") { taken.contains($0) } == "x 4.mp4")
    }

    @Test func aRecordingStillBeingWrittenHoldsItsName() {
        // Only the partial file exists: another recording in the same minute must not take its name.
        let taken: Set<String> = ["x.recording.mov"]
        #expect(ScreenRecordingFileNames.finalName(base: "x") { taken.contains($0) } == "x 2.mp4")
    }

    // MARK: Partial files

    @Test func thePartialNameIsDerivedFromTheFinalOne() {
        #expect(ScreenRecordingFileNames.partialName(forFinal: "2026-11-28 1430 Safari.mp4") == "2026-11-28 1430 Safari.recording.mov")
    }

    @Test func theFinalNameIsFoundAgainFromThePartialOne() {
        #expect(ScreenRecordingFileNames.finalName(forPartial: "2026-11-28 1430 Safari.recording.mov") == "2026-11-28 1430 Safari.mp4")
    }

    @Test func aNameWithDotsInItSurvivesTheRoundTrip() {
        let final = "2026-11-28 1430 Notes v1.2.mp4"
        let partial = ScreenRecordingFileNames.partialName(forFinal: final)
        #expect(ScreenRecordingFileNames.finalName(forPartial: partial) == final)
    }

    @Test func onlyPartialNamesAreRecognisedAsPartial() {
        #expect(ScreenRecordingFileNames.isPartial("a.recording.mov"))
        #expect(!ScreenRecordingFileNames.isPartial("a.mov"))
        #expect(!ScreenRecordingFileNames.isPartial("a.mp4"))
        #expect(!ScreenRecordingFileNames.isPartial("a.recording.mp4"))
        #expect(!ScreenRecordingFileNames.isPartial(".recording.mov"), "nothing before the suffix")
        #expect(ScreenRecordingFileNames.finalName(forPartial: "a.mov") == nil)
    }

    @Test func partialFilesAreFoundInAFolderListingInAStableOrder() {
        let names = ["b.recording.mov", "notes.txt", "a.mp4", "a.recording.mov", "c.recording.mp4", ".DS_Store"]
        #expect(ScreenRecordingFileNames.partials(in: names) == ["a.recording.mov", "b.recording.mov"])
    }

    @Test func theLeftoversOfAnInterruptedConversionAreToldApart() {
        let names = ["a.recording.mov", "a.recording.mp4", "b.mp4"]
        #expect(ScreenRecordingFileNames.scratchFiles(in: names) == ["a.recording.mp4"])
        #expect(ScreenRecordingFileNames.scratchName(forFinal: "a.mp4") == "a.recording.mp4")
        #expect(!ScreenRecordingFileNames.isScratch("a.recording.mov"))
    }
}
