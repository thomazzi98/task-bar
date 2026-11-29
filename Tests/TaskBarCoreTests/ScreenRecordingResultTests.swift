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
            .diskTooFull, .alreadyRecording, .captureFailed("x")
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
    }
}
