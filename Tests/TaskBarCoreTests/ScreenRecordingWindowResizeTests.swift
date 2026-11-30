import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: what a resized window leaves in the result")
struct WindowResizeResultTests {
    private func result(changes: Int, failures: Int, file: URL? = URL(fileURLWithPath: "/tmp/a.mp4")) -> ScreenRecordingResult {
        var statistics = ScreenRecordingStatistics()
        statistics.windowSizeChanges = changes
        statistics.windowFitFailures = failures
        return ScreenRecordingResult(
            file: file, duration: 30, bytes: 1, size: RecordingPixelSize(width: 100, height: 100),
            systemAudio: .recorded, microphone: .recorded, reason: .stoppedByPerson, statistics: statistics, target: .window(id: 5)
        )
    }

    @Test func aWindowThatWasFittedAfterEveryResizeSaysNothing() {
        #expect(result(changes: 4, failures: 0).notices.isEmpty, "the whole window stayed in the picture: nothing to apologise for")
    }

    @Test func aWindowThePictureCouldNotFollowIsToldAmongTheNotices() {
        #expect(result(changes: 4, failures: 1).notices.count == 1)
    }

    @Test func aRecordingWithNoFileSaysOnlyThatNothingWasSaved() {
        let none = result(changes: 4, failures: 1, file: nil)
        #expect(none.notices.count == 1)
    }

    @Test func geometryThatOnlyMovedAcrossTheScreenIsTheSameShape() {
        let before = RecordedFrameGeometry(
            contentRect: CGRect(x: 0, y: 0, width: 480, height: 302), contentScale: 1, scaleFactor: 2,
            screenRect: CGRect(x: 24, y: 500, width: 480, height: 302)
        )
        var moved = before
        moved.screenRect = CGRect(x: 300, y: 80, width: 480, height: 302)
        moved.pictures = 40
        #expect(before.hasSameShape(as: moved), "a window dragged about changes nothing in the recording")
        var resized = before
        resized.screenRect = CGRect(x: 24, y: 500, width: 800, height: 302)
        #expect(!before.hasSameShape(as: resized))
        var rescaled = before
        rescaled.contentScale = 0.6
        #expect(!before.hasSameShape(as: rescaled))
    }
}
