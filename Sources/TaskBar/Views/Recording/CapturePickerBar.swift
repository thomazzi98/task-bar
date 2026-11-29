import SwiftUI
import TaskBarCore

/// The control bar of the screen recorder's picker: what to record, which sounds, and Record.
///
/// It draws from `CapturePickerModel.bar` and sends every press to the model; what the buttons do
/// is decided by `CaptureSelection`.
struct CapturePickerBar: View {
    static let width: CGFloat = 500
    static let cornerRadius: CGFloat = 14

    let model: CapturePickerModel
    /// Draws the window colour behind the bar. The live bar sits on a blurring material instead, which
    /// a rendered snapshot has nothing to blur behind.
    var drawsOwnBackground = false

    private static let modes: [(value: CaptureSelection.Mode, label: String)] = [
        (.display, "Display"), (.window, "Window"), (.region, "Region")
    ]

    var body: some View {
        let state = model.bar
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                SegmentedControl(
                    options: Self.modes,
                    selection: Binding(get: { state.mode }, set: { model.perform(.selectMode($0)) })
                )
                .help("Display (1), Window (2) or Region (3). Tab switches between them.")
                .accessibilityElement(children: .contain)
                .accessibilityLabel("What to record")

                Rectangle().fill(Color.primary.opacity(0.14)).frame(width: 1, height: 16)

                IconButton(
                    symbol: state.capturesMicrophone ? "mic.fill" : "mic.slash.fill",
                    help: Self.microphoneHelp(isOn: state.capturesMicrophone),
                    isActive: state.capturesMicrophone
                ) { model.toggleMicrophone() }
                .accessibilityAddTraits(.isToggle)
                .accessibilityValue(state.capturesMicrophone ? "On" : "Off")

                IconButton(
                    symbol: state.capturesSystemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    help: Self.macAudioHelp(isOn: state.capturesSystemAudio),
                    isActive: state.capturesSystemAudio
                ) { model.toggleSystemAudio() }
                .accessibilityAddTraits(.isToggle)
                .accessibilityValue(state.capturesSystemAudio ? "On" : "Off")

                Spacer(minLength: 4)

                // Greyed rather than faded: a faded white label on a faded accent is unreadable in light mode.
                let isBlocked = state.recordBlockedReason != nil
                PillButton(
                    title: "Record", symbol: "record.circle",
                    tint: isBlocked ? .secondary : .accentColor, isProminent: !isBlocked
                ) { model.perform(.confirm) }
                    .disabled(isBlocked)
                    .help(state.recordBlockedReason ?? "Start recording (Return)")
                    .accessibilityHint(state.recordBlockedReason ?? "")

                IconButton(symbol: "xmark", help: "Cancel (Esc)") { model.perform(.cancel) }
            }

            Text(state.helpText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: false, vertical: true)

            if let note = model.note {
                Label(note, systemImage: "info.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .labelStyle(CompactNoteLabelStyle())
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: Self.width, alignment: .leading)
        .background {
            if drawsOwnBackground {
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.30), radius: 12, y: 4)
                    .overlay(
                        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    )
            }
        }
    }

    /// The state is said in words as well as in the symbol: it is the tooltip and what VoiceOver reads.
    static func microphoneHelp(isOn: Bool) -> String {
        isOn ? "Microphone: on. Your voice is recorded." : "Microphone: off. Your voice is not recorded."
    }

    static func macAudioHelp(isOn: Bool) -> String {
        isOn ? "Mac audio: on. Sound from this Mac is recorded." : "Mac audio: off. The recording has no sound from this Mac."
    }
}

/// A symbol and a line of text, the symbol a little apart and not competing with it.
private struct CompactNoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon.font(.system(size: 10.5))
            configuration.title
        }
    }
}
