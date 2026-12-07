import SwiftUI
import TaskBarCore

/// "Also record the screen", on the meeting's Ready card (the popover's and the panel's): one switch
/// that makes Start open the picker first and start the meeting and a screen recording together.
///
/// It is remembered in the draft, and in a preset when the preset carries it. When Start was pressed
/// and the picker was closed, the card says nothing was started, so nobody wonders why.
struct AlsoRecordScreenRow: View {
    @Environment(MeetingsViewModel.self) private var meetings

    /// What the row takes of the Ready card's height (the switch with its two lines), and what a
    /// notice adds when Start did nothing.
    static let height: Double = 64
    static let noticeHeight: Double = 52

    var body: some View {
        @Bindable var meetings = meetings
        if meetings.offersScreenRecording {
            let isBusy = meetings.screenRecorderIsBusy
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $meetings.draft.recordsScreen) {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                        Text(MeetingScreenStart.switchTitle).font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                }
                .toggleStyle(SwitchToggleStyle())
                .controlSize(.small)
                .disabled(meetings.isChoosingScreen)
                .onChange(of: meetings.draft.recordsScreen) { _, _ in meetings.screenNotice = nil }
                .help(MeetingScreenStart.switchDetail)
                Text(isBusy && meetings.draft.recordsScreen ? MeetingScreenStart.switchBusyDetail : MeetingScreenStart.switchDetail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let notice = meetings.screenNotice {
                    NoticeBanner(text: notice, symbol: "info.circle", tint: .secondary) { meetings.screenNotice = nil }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}
