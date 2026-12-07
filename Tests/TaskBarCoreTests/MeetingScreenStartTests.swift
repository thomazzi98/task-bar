import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meetings: Also record the screen")
struct MeetingScreenStartTests {
    @Test func withTheSwitchOffStartIsJustTheMeeting() {
        for available in [true, false] {
            for busy in [true, false] {
                #expect(MeetingScreenStart.plan(recordsScreen: false, screenRecordingIsAvailable: available, screenRecorderIsBusy: busy) == .meetingOnly)
            }
        }
    }

    @Test func withTheSwitchOnStartOpensThePickerFirst() {
        #expect(MeetingScreenStart.plan(recordsScreen: true, screenRecordingIsAvailable: true, screenRecorderIsBusy: false) == .chooseScreenFirst)
    }

    @Test func aMacThatCannotRecordTheScreenJustStartsTheMeeting() {
        #expect(MeetingScreenStart.plan(recordsScreen: true, screenRecordingIsAvailable: false, screenRecorderIsBusy: false) == .meetingOnly)
        #expect(MeetingScreenStart.plan(recordsScreen: true, screenRecordingIsAvailable: false, screenRecorderIsBusy: true) == .meetingOnly)
    }

    @Test func aRecordingThatIsAlreadyRunningStaysOnItsOwnAndTheMeetingStartsWithoutAnother() {
        #expect(MeetingScreenStart.plan(recordsScreen: true, screenRecordingIsAvailable: true, screenRecorderIsBusy: true)
            == .meetingOnlyBecauseTheScreenIsBusy)
        #expect(MeetingScreenStart.startedWithoutTheScreen.contains("stays on its own"))
    }

    @Test func choosingSaysNothingBecauseBothStart() {
        #expect(MeetingScreenStart.notice(for: .chosen) == nil)
    }

    @Test func closingThePickerStartsNeitherAndSaysSoWithTheWayToStartTheMeetingAlone() throws {
        let notice = try #require(MeetingScreenStart.notice(for: .cancelled))
        #expect(notice.contains("nothing was started"))
        #expect(notice.contains(MeetingScreenStart.switchTitle))
    }

    @Test func screenRecordingBeingOffStartsNeitherAndSaysWhy() throws {
        let reason = ScreenRecordingFailure.notPermitted.sentence
        let notice = try #require(MeetingScreenStart.notice(for: .notAllowed(reason)))
        #expect(notice.hasPrefix("Nothing was started."))
        #expect(notice.contains(reason))
    }

    @Test func theWordsSayWhatStartWillDoAndNeverPromiseMoreThanTheSwitchDoes() {
        #expect(MeetingScreenStart.switchDetail.contains("picker"))
        #expect(MeetingScreenStart.switchDetail.contains("closing it starts neither"))
        #expect(MeetingScreenStart.pickerNote.contains("starts with the meeting"))
        #expect(MeetingScreenStart.switchBusyDetail.contains("already running"))
    }
}

@Suite("Meetings: a preset that records the screen")
struct MeetingPresetScreenTests {
    @Test func aPresetDoesNotRecordTheScreenUnlessItSaysSo() {
        #expect(!MeetingPreset().recordsScreen)
    }

    @Test func theSwitchSurvivesASaveAndALoad() throws {
        let preset = MeetingPreset(name: "Client call", recordsScreen: true)
        let data = try JSONEncoder().encode(preset)
        #expect(try JSONDecoder().decode(MeetingPreset.self, from: data).recordsScreen)
    }

    @Test func aPresetFromBeforeTheSwitchLoadsWithItOffAndAnUnreadableOneToo() throws {
        let old = try JSONDecoder().decode(MeetingPreset.self, from: Data(#"{"name":"Old"}"#.utf8))
        #expect(!old.recordsScreen)
        let odd = try JSONDecoder().decode(MeetingPreset.self, from: Data(#"{"name":"Odd","recordsScreen":"yes"}"#.utf8))
        #expect(!odd.recordsScreen)
    }
}
