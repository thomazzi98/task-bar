import SwiftUI
import TaskBarCore

/// The four things worth one key during a call. Each carries its name and, on a small cap, the
/// letter of its shortcut; the tooltip has the whole combination, since every meeting key shares
/// its modifiers.
struct QuickActionBar: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        HStack(spacing: 6) {
            MeetingKeyButton(
                shortcut: .answer, action: .answerLastQuestion, help: "answer the last question",
                showsCue: meetings.questionIsWaiting, showsAuto: meetings.answersAutomatically
            )
            MeetingKeyButton(shortcut: .say, action: .whatToSayNow, help: "suggest what to say next")
            MeetingKeyButton(shortcut: .screen, action: .screenshot(question: nil), help: MeetingLabels.screenKeyHelp)
            MeetingKeyButton(shortcut: .recap, action: .catchUp, help: "recap the last five minutes")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}
