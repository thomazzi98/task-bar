import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: how it ends")
struct ScreenRecordingResultTests {
    private let window = CaptureTarget.window(id: 42)
    private let display = CaptureTarget.display(id: 1)
    private let region = CaptureTarget.region(displayID: 1, rect: CGRect(x: 0, y: 0, width: 100, height: 100))

    // MARK: Reasons

    @Test func onlyAPersonEndingItIsNormal() {
        #expect(ScreenRecordingEndReason.stoppedByPerson.isNormal)
        #expect(ScreenRecordingEndReason.stoppedFromSystem.isNormal)
        #expect(!ScreenRecordingEndReason.windowClosed.isNormal)
        #expect(!ScreenRecordingEndReason.displayDisconnected.isNormal)
        #expect(!ScreenRecordingEndReason.diskNearlyFull.isNormal)
        #expect(!ScreenRecordingEndReason.captureFailed("x").isNormal)
        #expect(!ScreenRecordingEndReason.writeFailed("x").isNormal)
    }

    @Test func choosingStopInMacOSIsANormalStopNotAnError() {
        let reason = ScreenRecordingEndReason.fromStreamError(
            code: ScreenRecordingEndReason.StreamErrorCode.userStopped, message: "stopped", target: display
        )
        #expect(reason == .stoppedFromSystem)
        #expect(reason.isNormal)
    }

    @Test func aStreamWithNothingLeftToCaptureMeansTheWindowClosedForAWindowRecording() {
        for code in [
            ScreenRecordingEndReason.StreamErrorCode.noWindowList,
            ScreenRecordingEndReason.StreamErrorCode.noCaptureSource
        ] {
            #expect(ScreenRecordingEndReason.fromStreamError(code: code, message: "", target: window) == .windowClosed)
        }
    }

    @Test func aStreamWithNothingLeftToCaptureMeansTheDisplayWentForADisplayOrARegion() {
        for target in [display, region] {
            for code in [
                ScreenRecordingEndReason.StreamErrorCode.noDisplayList,
                ScreenRecordingEndReason.StreamErrorCode.noCaptureSource
            ] {
                #expect(ScreenRecordingEndReason.fromStreamError(code: code, message: "", target: target) == .displayDisconnected)
            }
        }
    }

    @Test func anyOtherStreamErrorKeepsTheSystemsOwnText() {
        let reason = ScreenRecordingEndReason.fromStreamError(code: -3811, message: "internal error", target: display)
        #expect(reason == .captureFailed("internal error"))
    }

    @Test func everyReasonHasASentenceAndTheOnesThatEndedItByThemselvesSayTheRecordingIsSaved() {
        let all: [ScreenRecordingEndReason] = [
            .stoppedByPerson, .stoppedFromSystem, .windowClosed, .displayDisconnected, .diskNearlyFull,
            .captureFailed("x"), .writeFailed("x")
        ]
        for reason in all {
            #expect(!reason.sentence.isEmpty)
            if !reason.isNormal { #expect(reason.sentence.contains("saved")) }
        }
    }

    @Test func theSentenceNeverRepeatsTheSystemsText() {
        #expect(!ScreenRecordingEndReason.captureFailed("SCStreamErrorDomain -3811").sentence.contains("-3811"))
        #expect(!ScreenRecordingEndReason.writeFailed("/Users/someone/file").sentence.contains("someone"))
    }

    // MARK: Failures

    @Test func everyFailureHasASentence() {
        let all: [ScreenRecordingFailure] = [
            .notPermitted, .targetGone(window), .targetGone(display), .targetGone(region), .destinationNotWritable,
            .diskTooFull, .alreadyRecording, .captureFailed("x"), .cancelled
        ]
        for failure in all {
            #expect(!failure.sentence.isEmpty)
            #expect(failure.errorDescription == failure.sentence)
        }
    }

    @Test func aMissingWindowAndAMissingDisplayAreToldApart() {
        #expect(ScreenRecordingFailure.targetGone(window).sentence != ScreenRecordingFailure.targetGone(display).sentence)
        #expect(ScreenRecordingFailure.targetGone(display).sentence == ScreenRecordingFailure.targetGone(region).sentence)
    }

    @Test func aMissingPermissionPointsAtWhereToTurnItOn() {
        #expect(ScreenRecordingFailure.notPermitted.sentence.contains("System Settings"))
    }

    // MARK: Disk

    @Test func aRecordingStartsOnlyWithRoomForTheReserveAndSomeMinutes() {
        #expect(!RecordingDiskGuard.canStart(availableBytes: RecordingDiskGuard.minimumToStart - 1))
        #expect(RecordingDiskGuard.canStart(availableBytes: RecordingDiskGuard.minimumToStart))
        #expect(RecordingDiskGuard.minimumToStart > RecordingDiskGuard.reserve)
    }

    @Test func aFreshRecordingStopsWhenTheReserveIsAllThatIsLeft() {
        #expect(RecordingDiskGuard.mustStop(availableBytes: RecordingDiskGuard.reserve - 1, recordedBytes: 0))
        #expect(!RecordingDiskGuard.mustStop(availableBytes: RecordingDiskGuard.reserve, recordedBytes: 0))
    }

    @Test func theFloorRisesWithTheFileBecauseMakingTheMP4NeedsASecondCopy() {
        let recorded = 3 * RecordingDiskGuard.gigabyte
        #expect(RecordingDiskGuard.mustStop(availableBytes: 3 * RecordingDiskGuard.gigabyte, recordedBytes: recorded))
        #expect(!RecordingDiskGuard.mustStop(availableBytes: 4 * RecordingDiskGuard.gigabyte, recordedBytes: recorded))
    }

    @Test func aNegativeSizeIsTreatedAsNothingRecorded() {
        #expect(RecordingDiskGuard.mustStop(availableBytes: 0, recordedBytes: -5))
        #expect(!RecordingDiskGuard.mustStop(availableBytes: RecordingDiskGuard.reserve, recordedBytes: -5))
    }

    // MARK: Audio

    @Test func onlyRecordedAudioCountsAsRecorded() {
        #expect(RecordedAudio.recorded.wasRecorded)
        #expect(!RecordedAudio.notRequested.wasRecorded)
        #expect(!RecordedAudio.notAllowed.wasRecorded)
        #expect(!RecordedAudio.nothingArrived.wasRecorded)
        #expect(!RecordedAudio.mostlyLost.wasRecorded)
    }

    private func counters(received: Int, beforeStart: Int = 0, late: Int = 0, rejected: Int = 0) -> AudioMixer.SourceCounters {
        var counters = AudioMixer.SourceCounters()
        counters.framesReceived = received
        counters.framesBeforeStart = beforeStart
        counters.framesLate = late
        counters.framesRejected = rejected
        return counters
    }

    @Test func aSourceWhoseAudioReachedTheTrackWasRecorded() {
        let outcome = RecordedAudio.outcome(requested: true, allowed: true, counters: counters(received: 480_000))
        #expect(outcome == .recorded)
    }

    @Test func aSourceThatWasNotAskedForOrNotAllowedSaysSoWhateverItDelivered() {
        let busy = counters(received: 480_000)
        #expect(RecordedAudio.outcome(requested: false, allowed: true, counters: busy) == .notRequested)
        #expect(RecordedAudio.outcome(requested: true, allowed: false, counters: busy) == .notAllowed)
    }

    @Test func aSourceThatDeliveredNothingIsToldApartFromOneThatWasDroppedAsLate() {
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: counters(received: 0)) == .nothingArrived)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: counters(received: 480_000, late: 480_000)) == .mostlyLost)
    }

    @Test func aSourceWithMostOfItsAudioDroppedAsLateWasNotReallyRecorded() {
        let mostlyLate = counters(received: 100_000, late: 60_000)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: mostlyLate) == .mostlyLost)
        let mostlyRefused = counters(received: 100_000, rejected: 90_000)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: mostlyRefused) == .mostlyLost)
    }

    @Test func aFewLateBuffersWhileTheClocksSettleAreNotWorthAWarning() {
        let fewLate = counters(received: 480_000, late: 4_800)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: fewLate) == .recorded)
        let exactlyHalf = counters(received: 100_000, late: 50_000)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: exactlyHalf) == .recorded, "more than half, not half")
    }

    @Test func audioCapturedBeforeTheTrackBeganCountsNeitherWayAndNothingElseMeansNothingArrived() {
        // Half of what arrived predates the first picture; the rest was all placed.
        let early = counters(received: 100_000, beforeStart: 50_000)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: early) == .recorded)
        let allEarly = counters(received: 100_000, beforeStart: 100_000)
        #expect(RecordedAudio.outcome(requested: true, allowed: true, counters: allEarly) == .nothingArrived)
    }

    @Test func theFramesThatReachedTheTrackAreWhatWasDeliveredLessWhatDidNot() {
        let figures = counters(received: 1_000, beforeStart: 100, late: 200, rejected: 50)
        #expect(figures.framesDropped == 250)
        #expect(figures.framesPlaced == 650)
        #expect(counters(received: 10, late: 40).framesPlaced == 0, "never negative")
    }

    @Test func everyAudioProblemHasASentenceForEachSourceAndAnOrdinaryOneHasNone() {
        for source in AudioMixer.Source.allCases {
            for problem in [RecordedAudio.notAllowed, .nothingArrived, .mostlyLost] {
                #expect(problem.sentence(for: source)?.isEmpty == false)
            }
            #expect(RecordedAudio.recorded.sentence(for: source) == nil)
            #expect(RecordedAudio.notRequested.sentence(for: source) == nil)
        }
        #expect(RecordedAudio.mostlyLost.sentence(for: .system) != RecordedAudio.mostlyLost.sentence(for: .microphone))
        #expect(RecordedAudio.mostlyLost.sentence(for: .system) != RecordedAudio.nothingArrived.sentence(for: .system))
    }

    // MARK: The file

    private func result(
        file: URL? = URL(fileURLWithPath: "/tmp/a.mp4"), systemAudio: RecordedAudio = .recorded, microphone: RecordedAudio = .recorded
    ) -> ScreenRecordingResult {
        ScreenRecordingResult(
            file: file, duration: 10, bytes: 1_000, size: RecordingPixelSize(width: 100, height: 100),
            systemAudio: systemAudio, microphone: microphone, reason: .stoppedByPerson
        )
    }

    @Test func anOrdinaryRecordingHasNothingToBeTold() {
        #expect(result().notices.isEmpty)
        #expect(result(systemAudio: .notRequested, microphone: .notRequested).notices.isEmpty)
    }

    @Test func aFileWithNoPictureIsSaidToHaveNone() {
        var audioOnly = result()
        audioOnly.hasNoPicture = true
        #expect(audioOnly.notices.count == 1)
    }

    @Test func aMovieInsteadOfAnMP4IsSaid() {
        var movie = result()
        movie.isMovieInsteadOfMP4 = true
        #expect(movie.notices.count == 1)
    }

    @Test func aRecordingWithNoFileSaysNothingWasRecordedUnlessItIsWaitingForTheNextLaunch() {
        let nothing = result(file: nil)
        #expect(nothing.notices.count == 1)
        var waiting = result(file: nil)
        waiting.isLeftForRecovery = true
        #expect(waiting.notices.count == 1)
        #expect(waiting.notices != nothing.notices)
    }

    @Test func aProblemWithAnAudioSourceIsAddedToWhatTheFileSays() {
        let lost = result(microphone: .mostlyLost)
        #expect(lost.notices == [RecordedAudio.mostlyLost.sentence(for: .microphone)].compactMap { $0 })
        var several = result(systemAudio: .nothingArrived, microphone: .notAllowed)
        several.hasNoPicture = true
        #expect(several.notices.count == 3)
    }

    @Test func aFileHoldingNoTimeIsDiscardedAndOneThatCouldNotBeReadIsKept() {
        #expect(RecordedFileVerdict.judge(framesWritten: 300, duration: 0) == .discard)
        #expect(RecordedFileVerdict.judge(framesWritten: 0, duration: 0) == .discard)
        #expect(RecordedFileVerdict.judge(framesWritten: 300, duration: nil) == .keep, "unknown is not empty")
        #expect(RecordedFileVerdict.judge(framesWritten: 300, duration: .nan) == .keep)
    }

    @Test func aFileWithSoundAndNoPictureIsKeptButNotAsAnOrdinaryRecording() {
        #expect(RecordedFileVerdict.judge(framesWritten: 0, duration: 12) == .keepWithoutPicture)
        #expect(RecordedFileVerdict.judge(framesWritten: 1, duration: 0.2) == .keep)
    }

    @Test func theTimeLimitsAreGenerousAndOrdered() {
        #expect(ScreenRecordingLimits.captureStop >= .seconds(10))
        #expect(ScreenRecordingLimits.writerFinish >= ScreenRecordingLimits.captureStop)
        #expect(ScreenRecordingLimits.startAbort > .zero)
    }
}
