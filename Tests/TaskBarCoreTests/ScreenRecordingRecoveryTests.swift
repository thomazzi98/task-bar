import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: what recovery may touch")
struct ScreenRecordingRecoveryTests {
    private typealias Recovery = ScreenRecordingRecovery

    private func layout(_ types: [String], brand: String = "qt  ", truncated: Bool = false, mdatSize: UInt64 = 5_000) -> Recovery.Layout {
        var offset: UInt64 = 0
        let atoms = types.enumerated().map { index, type -> MovieAtom in
            let size: UInt64 = type == "mdat" ? mdatSize : 100
            defer { offset += size }
            return MovieAtom(
                type: type, offset: offset, size: size, isTruncated: truncated && index == types.count - 1,
                majorBrand: type == "ftyp" ? brand : nil
            )
        }
        return .read(MovieLayout(atoms: atoms))
    }

    private func facts(
        _ layout: Recovery.Layout, bytes: Int64 = 10_000, duration: TimeInterval? = nil, inUse: Bool = false
    ) -> Recovery.PartialFacts {
        Recovery.PartialFacts(layout: layout, bytes: bytes, duration: duration, isInUse: inUse)
    }

    /// What a crash leaves after the writer got as far as a few fragments.
    private var fragmented: Recovery.Layout { layout(["ftyp", "wide", "mdat", "moov", "moof", "mdat", "moof", "mdat"]) }

    // MARK: Converting

    @Test func aFragmentedMovieWithATimeInItIsFinished() {
        #expect(Recovery.decide(facts(fragmented, duration: 7.5)) == .convert)
    }

    @Test func aFragmentedMovieCutOffInTheMiddleOfAFragmentIsStillFinished() {
        let cut = layout(["ftyp", "wide", "mdat", "moov", "moof", "mdat"], truncated: true)
        #expect(Recovery.decide(facts(cut, duration: 3)) == .convert)
    }

    @Test func aMovieTheWriterClosedButNobodyConvertedIsFinishedToo() {
        // `ftyp wide mdat moov`, the layout the writer leaves when it closes the file, which is what a
        // recording leaves if the app died during the conversion or stopping gave up on the writer.
        let closed = layout(["ftyp", "wide", "mdat", "moov"])
        #expect(Recovery.decide(facts(closed, duration: 4.2)) == .convert)
    }

    @Test func aMovieThatOnlyLooksLikeTheWritersClosedOneIsNot() {
        let otherBrand = layout(["ftyp", "wide", "mdat", "moov"], brand: "isom")
        #expect(Recovery.decide(facts(otherBrand, duration: 4.2)) == .leave(.notOurs))
        let extra = layout(["ftyp", "wide", "mdat", "moov", "free"])
        #expect(Recovery.decide(facts(extra, duration: 4.2)) == .leave(.notOurs))
        let indexFirst = layout(["ftyp", "moov", "mdat"])
        #expect(Recovery.decide(facts(indexFirst, duration: 4.2)) == .leave(.notOurs))
        let cut = layout(["ftyp", "wide", "mdat", "moov"], truncated: true)
        #expect(Recovery.decide(facts(cut, duration: 4.2)) == .leave(.notOurs))
    }

    @Test func aClosedMovieWhoseLengthCannotBeReadIsLeftAndReported() {
        let closed = layout(["ftyp", "wide", "mdat", "moov"])
        #expect(Recovery.decide(facts(closed, duration: nil)) == .leave(.durationUnknown))
    }

    // MARK: Never on weak evidence

    @Test func aLengthThatCouldNotBeReadIsAFailureToReportAndNeverAReasonToDelete() {
        let decision = Recovery.decide(facts(fragmented, duration: nil))
        #expect(decision == .leave(.durationUnknown))
        #expect(Recovery.LeaveReason.durationUnknown.isFailure)
    }

    @Test func aLengthThatIsNotANumberIsNotAKnownLength() {
        #expect(Recovery.decide(facts(fragmented, duration: .nan)) == .leave(.durationUnknown))
    }

    @Test func aFileThatCouldNotBeReadIsLeftAlone() {
        #expect(Recovery.decide(facts(.unreadable, bytes: 0)) == .leave(.unreadable))
        #expect(Recovery.LeaveReason.unreadable.isFailure)
    }

    @Test func aMovieThatIsNotFragmentedIsNotOneOfOursAndIsLeftAlone() {
        let flat = layout(["ftyp", "moov", "mdat"])
        #expect(Recovery.decide(facts(flat, duration: 60)) == .leave(.notOurs))
        #expect(!Recovery.LeaveReason.notOurs.isFailure)
    }

    @Test func somethingThatIsNotAMovieAtAllIsLeftAlone() {
        #expect(Recovery.decide(facts(.read(MovieLayout(atoms: [])), bytes: 4_096)) == .leave(.notOurs))
    }

    @Test func aMovieWithAnIndexAndFragmentsButNoTimeIsNotOneOfOursEither() {
        #expect(Recovery.decide(facts(fragmented, duration: 0)) == .leave(.notOurs))
    }

    @Test func aFileBeingWrittenRightNowIsNeverTouchedWhateverItLooksLike() {
        #expect(Recovery.decide(facts(fragmented, duration: 5, inUse: true)) == .leave(.inUse))
        #expect(Recovery.decide(facts(.read(MovieLayout(atoms: [])), bytes: 0, inUse: true)) == .leave(.inUse))
        #expect(Recovery.decide(facts(.unreadable, bytes: 0, inUse: true)) == .leave(.inUse))
        #expect(!Recovery.LeaveReason.inUse.isFailure)
    }

    // MARK: Discarding

    @Test func aFileWithNothingInItAtAllIsDiscarded() {
        #expect(Recovery.decide(facts(.read(MovieLayout(atoms: [])), bytes: 0)) == .discard)
    }

    @Test func aFileWithOnlyTheWritersOpeningBytesIsDiscarded() {
        let opening = layout(["ftyp", "wide", "mdat"], mdatSize: 8)
        #expect(Recovery.decide(facts(opening, bytes: 36)) == .discard)
    }

    @Test func aFileWithMediaDataAndNoIndexIsNotEmptyAndIsKept() {
        // The app died after the writer put data in the file and before it wrote the first index.
        // Nothing can play it, but it is not empty, so nothing deletes it.
        let noIndex = layout(["ftyp", "wide", "mdat"], mdatSize: 45_000)
        #expect(Recovery.decide(facts(noIndex, bytes: 45_028)) == .leave(.noIndex))
        #expect(Recovery.LeaveReason.noIndex.isFailure, "it is something of the person's that did not come back")
    }

    @Test func anUnknownAtomBeforeAnyIndexMeansItIsNotTheWritersOpening() {
        let strange = layout(["ftyp", "wide", "abcd"])
        #expect(Recovery.decide(facts(strange, bytes: 400)) == .leave(.noIndex))
    }

    @Test func discardingNeedsTheFileToHaveBeenReadAndThereforeNeverFollowsAFailedRead() {
        // Zero bytes is the only "empty" that does not depend on reading the layout, and an unreadable
        // file is still left alone even then.
        #expect(Recovery.decide(facts(.unreadable, bytes: 0)) == .leave(.unreadable))
    }

    // MARK: Conversion leftovers

    @Test func aLeftoverIsRemovedOnlyWhenItsPartialMovieIsBesideIt() {
        #expect(Recovery.decideScratch(siblingMovieExists: true, siblingMovieIsInUse: false) == .remove)
        #expect(Recovery.decideScratch(siblingMovieExists: false, siblingMovieIsInUse: false) == .leave,
                "a .recording.mp4 with no movie beside it is somebody else's file")
    }

    @Test func aLeftoverOfARecordingBeingFinishedRightNowIsLeftAlone() {
        #expect(Recovery.decideScratch(siblingMovieExists: true, siblingMovieIsInUse: true) == .leave)
    }

    @Test func theMovieBesideALeftoverIsFoundByName() {
        #expect(ScreenRecordingFileNames.partialName(forScratch: "2026-11-28 1430 Safari.recording.mp4") == "2026-11-28 1430 Safari.recording.mov")
        #expect(ScreenRecordingFileNames.partialName(forScratch: "2026-11-28 1430 Safari.mp4") == nil)
        #expect(ScreenRecordingFileNames.partialName(forScratch: "a.recording.mov") == nil)
    }
}
