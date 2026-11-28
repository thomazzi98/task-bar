import Foundation
import Testing
@testable import TaskBarCore

@Suite("What a recording that is getting ready waits for")
struct PreparationStepTests {
    @Test func theMicrophonePromptComesFirst() {
        let step = PreparationStep.current(isAskingForMicrophone: true, speechModel: .downloading(0.2), language: .portugueseBrazil)
        #expect(step == .microphone)
        #expect(step.text == "Asking for the microphone…")
    }

    @Test func aDownloadNamesTheLanguageAndTheProgress() {
        let step = PreparationStep.current(isAskingForMicrophone: false, speechModel: .downloading(0.42), language: .portugueseBrazil)
        #expect(step.text == "Downloading the Brazilian Portuguese speech model… 42%")
    }

    @Test func withoutAProgressFigureTheSentenceHasNoNumber() {
        let step = PreparationStep.current(isAskingForMicrophone: false, speechModel: .downloading(nil), language: .englishUS)
        #expect(step.text == "Downloading the English speech model…")
    }

    @Test func otherwiseItIsStarting() {
        for model in [SpeechModelState.installed, .unknown, .notInstalled, .unsupported] {
            let step = PreparationStep.current(isAskingForMicrophone: false, speechModel: model, language: .englishUS)
            #expect(step == .starting)
            #expect(step.text == "Starting…")
        }
    }
}

@Suite("The title of the next meeting")
struct DraftTitleTests {
    private let now = referenceDate
    private let defaultTitle = "Meeting · Wed 18 Nov 11:06"

    private func event(_ title: String, from start: TimeInterval, to end: TimeInterval) -> MeetingCalendarEvent {
        MeetingCalendarEvent(id: title, title: title, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end))
    }

    private func resolve(
        title: String = "", event: MeetingCalendarEvent? = nil, continues: Bool = false, inProgress: MeetingCalendarEvent? = nil
    ) -> DraftTitle.Resolution {
        DraftTitle.resolve(
            title: title, event: event, continuesAMeeting: continues, inProgress: inProgress, now: now, defaultTitle: defaultTitle
        )
    }

    @Test func aMeetingNobodyNamedGetsTheTimeItStartsAt() {
        #expect(resolve() == DraftTitle.Resolution(title: defaultTitle, event: nil))
    }

    @Test func theCalendarEventInProgressNamesItAndIsKept() {
        let standup = event("Daily standup", from: -300, to: 900)
        let result = resolve(inProgress: standup)
        #expect(result.title == "Daily standup")
        #expect(result.event == standup)
    }

    @Test func aTitleTheAppMadeUpEarlierIsMadeAgain() {
        // ⌃⌥M then Return, an hour after the card was last opened.
        let result = resolve(title: "Meeting · Wed 18 Nov 09:58")
        #expect(result == DraftTitle.Resolution(title: defaultTitle, event: nil))
        let withEvent = resolve(title: "Meeting · Wed 18 Nov 09:58", inProgress: event("Design review", from: -60, to: 1800))
        #expect(withEvent.title == "Design review")
    }

    @Test func aTitleThePersonTypedIsKept() {
        let typed = resolve(title: "Client call: Acme", inProgress: event("Daily standup", from: -300, to: 900))
        #expect(typed.title == "Client call: Acme")
        #expect(typed.event == nil)
    }

    @Test func theNameOfAnEventThatIsOverIsNotKept() {
        let over = event("Design review", from: -7_200, to: -3_600)
        let result = resolve(title: "Design review", event: over)
        #expect(result == DraftTitle.Resolution(title: defaultTitle, event: nil))
        let stillOn = event("Design review", from: -600, to: 1_800)
        #expect(resolve(title: "Design review", event: stillOn, inProgress: stillOn).event == stillOn)
    }

    @Test func anEventThreeMinutesAwayNamesTheMeetingAndIsKeptWhenTheCardIsOpenedAgain() {
        // The Record pill is offered from five minutes before, so the draft carries an event that has
        // not started: opening the card again a minute later must not throw it away.
        let soon = event("Design review", from: 180, to: 2_000)
        let first = resolve(inProgress: soon)
        #expect(first.title == "Design review")
        #expect(first.event == soon)
        let again = resolve(title: first.title, event: first.event, inProgress: soon)
        #expect(again.event == soon)
        #expect(again.title == "Design review")
        // Without the calendar's help the carried event is still kept: it has not ended.
        #expect(resolve(title: "Design review", event: soon).event == soon)
    }

    @Test func anEventThatJustEndedIsNotKept() {
        // One second over: the title the draft got from it is made again, and it is not attached.
        let justOver = event("Design review", from: -1_800, to: -1)
        #expect(resolve(title: "Design review", event: justOver) == DraftTitle.Resolution(title: defaultTitle, event: nil))
        // An event ends at its end, as the Record pill counts it, so one ending this very second is over too.
        let endsNow = event("Design review", from: -1_800, to: 0)
        #expect(resolve(title: "Design review", event: endsNow) == DraftTitle.Resolution(title: defaultTitle, event: nil))
        // A second before the end it is still on.
        let almostOver = event("Design review", from: -1_800, to: 1)
        #expect(resolve(title: "Design review", event: almostOver).event == almostOver)
    }

    @Test func aContinuationKeepsTheTitleMadeFromTheEarlierMeeting() {
        let result = resolve(title: "Design review (continued)", continues: true, inProgress: event("Standup", from: -60, to: 600))
        #expect(result.title == "Design review (continued)")
    }
}

@Suite("Claude Code's sign-in")
struct ClaudeSignInTests {
    @Test func theCommandsOwnAnswerIsAllThatIsRead() {
        #expect(ClaudeSignInProbe.interpret(Data(#"{"loggedIn": true, "email": "x@y.z"}"#.utf8)) == .signedIn)
        #expect(ClaudeSignInProbe.interpret(Data(#"{"loggedIn": false}"#.utf8)) == .signedOut)
        #expect(ClaudeSignInProbe.interpret(Data("not json".utf8)) == .unknown)
        #expect(ClaudeSignInProbe.interpret(Data(#"{"status": "ok"}"#.utf8)) == .unknown)
        #expect(ClaudeSignInProbe.interpret(Data()) == .unknown)
    }

    private func script(_ body: String, in directory: TemporaryDirectory) throws -> URL {
        let url = directory.url.appendingPathComponent("claude")
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func itAsksTheCLIForItsStatusAndNothingElse() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let signedIn = try script(#"[ "$1 $2" = "auth status" ] && echo '{"loggedIn": true}'"#, in: directory)
        #expect(await ClaudeSignInProbe.check(executable: signedIn) == .signedIn)
    }

    @Test func aSignedOutCLIEvenWithAFailingExitCodeIsSignedOut() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let signedOut = try script(#"echo '{"loggedIn": false}'; exit 1"#, in: directory)
        #expect(await ClaudeSignInProbe.check(executable: signedOut) == .signedOut)
    }

    @Test func aCLIThatCannotAnswerLeavesItUnknown() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let broken = try script("echo oops >&2; exit 2", in: directory)
        #expect(await ClaudeSignInProbe.check(executable: broken) == .unknown)
        let slow = try script("sleep 5", in: directory)
        #expect(await ClaudeSignInProbe.check(executable: slow, timeout: 0.3) == .unknown)
        #expect(await ClaudeSignInProbe.check(executable: directory.url.appendingPathComponent("missing")) == .unknown)
    }
}
