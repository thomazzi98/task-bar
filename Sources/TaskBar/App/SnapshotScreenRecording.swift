import Foundation
import TaskBarCore

/// Sample screen recordings for the snapshot scenes of the Meetings tab, its list and Settings.
/// Nothing here records or reads a file: the rows are made up, like the rest of the sample data.
extension DemoData {
    /// Puts the screen recorder in a state, and closes its list. Every scene that does not show a
    /// recording starts from here, so one that does cannot leak into the next.
    func resetScreenRecording(in environment: AppEnvironment) {
        environment.screenRecording.applyPreview(phase: .idle)
    }

    /// A display being recorded for two minutes and fourteen seconds, with the Meetings tab's card.
    func showScreenRecording(
        in environment: AppEnvironment, phase: ScreenRecordingPhase = .recording, belongsToMeeting: Bool = false,
        finishingProgress: Double? = nil, countdownRemaining: Int? = nil
    ) {
        environment.screenRecording.applyPreview(
            phase: phase, subject: "Built-in Retina Display", elapsed: 134, belongsToMeeting: belongsToMeeting,
            finishingProgress: finishingProgress, countdownRemaining: countdownRemaining
        )
    }

    /// Screen Recording is off, so no picker was shown, and the notice says what to do.
    func showScreenRecordingPermissionNotice(in environment: AppEnvironment) {
        environment.screenRecording.applyPreview(
            phase: .idle, problem: ScreenRecordingProblem(failure: .notPermitted)
        )
    }

    /// The last recording, which ended by itself because its window was closed, and where the
    /// microphone was not recorded.
    func showScreenRecordingOutcome(in environment: AppEnvironment, now: Date = Date()) {
        let calendar = Calendar.current
        let startedAt = calendar.date(bySettingHour: 9, minute: 15, second: 0, of: now) ?? now
        let name = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: "Chrome")
        let file = URL(fileURLWithPath: "/tmp/preview/Recordings/\(name).mp4")
        let result = ScreenRecordingResult(
            file: file, duration: 252, bytes: 18_400_000, size: RecordingPixelSize(width: 2_560, height: 1_440),
            systemAudio: .recorded, microphone: .notAllowed, reason: .windowClosed
        )
        environment.screenRecording.applyPreview(
            phase: .idle, outcome: ScreenRecordingOutcome(result: result, subject: "Chrome", endedByItself: true)
        )
    }

    /// The list with a recording of each kind: on its own, in a meeting, one that ended by itself and
    /// one whose microphone was not recorded.
    func installScreenRecordings(in environment: AppEnvironment, now: Date = Date()) {
        let calendar = Calendar.current
        func start(daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        let megabyte: Int64 = 1_048_576
        func item(
            _ startedAt: Date, _ subject: String, minutes: Double, megabytes: Int64, owner: ScreenRecordingOwner? = nil
        ) -> ScreenRecordingItem {
            let name = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: subject)
            let folder = owner == nil ? "Recordings" : "Meetings/\(owner?.folderName ?? "")/recordings"
            return ScreenRecordingItem(
                file: URL(fileURLWithPath: "/tmp/preview/\(folder)/\(name).mp4"),
                name: name, startedAt: startedAt, bytes: megabytes * megabyte,
                duration: owner == nil ? nil : minutes * 60, owner: owner,
                microphone: owner == nil ? nil : .recorded
            )
        }
        let review = ScreenRecordingOwner(folderName: "2026-11-28 1000 Design review", title: "Design review: onboarding")
        let items = [
            item(start(daysAgo: 0, 10, 42), "Built-in Retina Display", minutes: 12.1, megabytes: 58),
            item(start(daysAgo: 0, 10, 12), "Safari", minutes: 31, megabytes: 142, owner: review),
            item(start(daysAgo: 0, 9, 15), "Chrome", minutes: 4.2, megabytes: 18),
            item(start(daysAgo: 1, 17, 20), "Region", minutes: 1.3, megabytes: 6),
            item(start(daysAgo: 3, 11, 0), "Built-in Retina Display", minutes: 24, megabytes: 96)
        ]
        let durations = Dictionary(uniqueKeysWithValues: [
            (items[0].id, 728.0), (items[2].id, 252.0), (items[3].id, 78.0), (items[4].id, 1_440.0)
        ])
        let notes = [
            items[2].id: ScreenRecordingEndReason.windowClosed.sentence,
            items[3].id: RecordedAudio.notAllowed.sentence(for: .microphone) ?? ""
        ]
        environment.screenRecording.applyPreviewList(items, durations: durations, notes: notes)
    }

    /// The first sample meeting with one screen recording that began forty seconds in and was paused for
    /// half a minute, so that the transcript shows the play control on the lines the video holds and
    /// none on those before it, inside the pause and after it.
    func installTranscriptRecording(in environment: AppEnvironment) {
        guard let entry = environment.meetings.history.first else { return }
        let owner = ScreenRecordingOwner(folderName: entry.folder.name, title: entry.meeting.displayTitle)
        let startedAt = entry.meeting.startedAt.addingTimeInterval(40)
        let name = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: "Safari")
        var detail = Self.designReviewDetail(for: entry, in: environment)
        detail.screenRecordings = [
            ScreenRecordingItem(
                file: entry.folder.recordingsDirectory.appendingPathComponent("\(name).mp4"),
                name: name, startedAt: startedAt, bytes: 30 * 1_048_576, duration: 240, owner: owner,
                microphone: .recorded, offsetSeconds: 40, pauses: [RecordedPause(start: 100, end: 130)]
            )
        ]
        environment.meetings.applyPreviewDetail(detail, for: entry)
    }

    /// The first sample meeting's screen with two screen recordings made during it: one that went as
    /// asked, and one that ended early.
    func installMeetingScreenRecordings(in environment: AppEnvironment, now: Date = Date()) {
        guard let entry = environment.meetings.history.first else { return }
        let owner = ScreenRecordingOwner(folderName: entry.folder.name, title: entry.meeting.displayTitle)
        let started = entry.meeting.startedAt
        func recording(_ offsetMinutes: Double, _ subject: String, minutes: Double, megabytes: Int64, endNote: String? = nil)
            -> ScreenRecordingItem {
            let startedAt = started.addingTimeInterval(offsetMinutes * 60)
            let name = ScreenRecordingFileNames.baseName(startedAt: startedAt, name: subject)
            return ScreenRecordingItem(
                file: entry.folder.recordingsDirectory.appendingPathComponent("\(name).mp4"),
                name: name, startedAt: startedAt, bytes: megabytes * 1_048_576, duration: minutes * 60,
                owner: owner, microphone: .recorded, endNote: endNote, offsetSeconds: offsetMinutes * 60
            )
        }
        var detail = Self.designReviewDetail(for: entry, in: environment)
        detail.screenRecordings = [
            recording(12, "Safari", minutes: 18, megabytes: 82),
            recording(31, "Built-in Retina Display", minutes: 9, megabytes: 41, endNote: ScreenRecordingEndReason.displayDisconnected.sentence)
        ]
        environment.meetings.applyPreviewDetail(detail, for: entry)
    }
}
