import Testing
@testable import TaskBarCore

@Suite("Whisper failure policy")
struct WhisperFailurePolicyTests {
    private func fail(_ policy: inout WhisperFailurePolicy, times: Int, duringMeeting: Bool) -> [WhisperFailurePolicy.Action] {
        (0..<times).map { _ in policy.failed(duringMeeting: duringMeeting) }
    }

    @Test func theThirdFailureInARowRestartsTheServer() {
        var policy = WhisperFailurePolicy()
        #expect(fail(&policy, times: 3, duringMeeting: true) == [.none, .none, .restartServer])
        // And counting starts again.
        #expect(fail(&policy, times: 3, duringMeeting: true) == [.none, .none, .restartServer])
    }

    @Test func aSuccessInBetweenStartsTheCountAgain() {
        var policy = WhisperFailurePolicy()
        _ = fail(&policy, times: 2, duringMeeting: true)
        policy.succeeded()
        #expect(fail(&policy, times: 2, duringMeeting: true) == [.none, .none])
    }

    @Test func aMeetingIsGivenUpAfterTheFourthRestart() {
        var policy = WhisperFailurePolicy()
        for _ in 0..<WhisperFailurePolicy.restartsBeforeGivingUp {
            #expect(fail(&policy, times: 3, duringMeeting: true).last == .restartServer)
            #expect(!policy.hasGivenUp)
        }
        #expect(fail(&policy, times: 3, duringMeeting: true).last == .giveUpOnMeeting)
        #expect(policy.hasGivenUp)
        #expect(!policy.allows(forMeeting: true))
    }

    @Test func aDictationIsNeverRefusedBecauseAMeetingGaveUp() {
        var policy = WhisperFailurePolicy()
        _ = fail(&policy, times: 12, duringMeeting: true)
        #expect(policy.hasGivenUp)
        #expect(!policy.allows(forMeeting: true))
        // The case that used to leave dictation silently refused until the next meeting.
        #expect(policy.allows(forMeeting: false))
    }

    @Test func givingUpEndsWithTheMeeting() {
        var policy = WhisperFailurePolicy()
        _ = fail(&policy, times: 12, duringMeeting: true)
        policy.resetForMeeting()
        #expect(!policy.hasGivenUp)
        #expect(policy.allows(forMeeting: true))
        // The count of restarts is the meeting's too.
        #expect(fail(&policy, times: 3, duringMeeting: true).last == .restartServer)
    }

    @Test func dictationFailuresRestartTheServerButNeverGiveUpOnAMeeting() {
        var policy = WhisperFailurePolicy()
        let actions = fail(&policy, times: 30, duringMeeting: false)
        #expect(actions.filter { $0 == .restartServer }.count == 10)
        #expect(!actions.contains(.giveUpOnMeeting))
        #expect(!policy.hasGivenUp)
        #expect(policy.allows(forMeeting: true))
    }
}
