import SwiftUI
import TaskBarCore

/// What the Ready card checks before a recording, one row each: the microphone, the Mac's audio,
/// the speech model and Claude Code. Takes its rows as plain values, so any state can be drawn
/// without a meeting behind it.
struct PreflightSection: View {
    let items: [PreflightItem]
    let onAction: (PreflightAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MeetingPreflight.rowSpacing) {
            Text("BEFORE YOU START")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(height: MeetingPreflight.headerHeight - 10, alignment: .bottom)
            ForEach(items) { item in
                PreflightRow(item: item, onAction: onAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Before you start")
    }
}

/// One check: a state, what it says, and the buttons that fix it. A single button stands beside
/// the text; several go on a line under it (`PreflightItem.buttonsWrap`), which is also what the
/// height estimate in the core assumes.
struct PreflightRow: View {
    let item: PreflightItem
    let onAction: (PreflightAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MeetingPreflight.rowSpacing) {
            HStack(alignment: .top, spacing: 8) {
                StateMark(state: item.state)
                    .frame(width: 14, height: MeetingPreflight.rowHeight)

                VStack(alignment: .leading, spacing: 1) {
                    (Text(item.title).font(.system(size: 11.5, weight: .medium))
                        + Text("  \(item.detail)").font(.system(size: 11.5)).foregroundColor(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                    if let hint = item.hint {
                        Text(hint)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // The first line is centred on a button's height, so a button beside it lines up.
                .padding(.vertical, (MeetingPreflight.rowHeight - 14) / 2)
                .frame(maxWidth: .infinity, alignment: .leading)

                if !item.buttonsWrap { buttons }
            }
            if item.buttonsWrap {
                buttons.padding(.leading, 22)
            }
        }
        // The call app's own mute is out of TaskBar's sight, which a row that says "allowed" does not.
        .help(item.kind == .microphone ? MeetingLabels.microphoneRowHelp : "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title): \(item.detail)")
    }

    private var buttons: some View {
        HStack(spacing: 5) {
            ForEach(item.actions, id: \.self) { action in
                // The first button of a row that needs something is the one to press.
                PillButton(
                    title: action.title,
                    tint: item.state == .needsAction && action == item.actions.first ? .accentColor : .secondary
                ) { onAction(action) }
                .help(action.help)
            }
        }
        .fixedSize()
        .frame(height: MeetingPreflight.rowHeight)
    }
}

/// The symbol in front of a row. The state is also in the words, so colour never carries it alone.
private struct StateMark: View {
    let state: PreflightItem.State

    var body: some View {
        switch state {
        case .ok:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .needsAction:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
        case .working:
            ProgressView().controlSize(.small).scaleEffect(0.6)
        case .notice:
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}
