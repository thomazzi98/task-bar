import SwiftUI

/// The Meetings tab. A placeholder until recording and transcripts are wired in.
struct MeetingsView: View {
    var body: some View {
        EmptyStateView(
            symbol: "waveform",
            title: "No meetings yet",
            message: "Record any call. TaskBar transcribes your microphone and this Mac's audio on this Mac, and Claude helps while you talk."
        )
    }
}
