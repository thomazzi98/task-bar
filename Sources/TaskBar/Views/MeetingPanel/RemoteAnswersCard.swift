import SwiftUI
import TaskBarCore

/// "Show answers on another device": what it is, what it exposes, the code to scan once it is on, who
/// is reading, and how to stop it. Drawn over the panel from its `…` menu or the header's chip.
///
/// It takes its state as plain values, so a snapshot can draw any of them. The words follow the
/// product rule: say what happens and what it does not protect, and never call it secure or private.
struct RemoteAnswersCard: View {
    let phase: MeetingRemoteViewModel.Phase
    let url: String?
    let readers: Int
    let problem: RemoteProblem?
    let canTurnOn: Bool
    let onTurnOn: () -> Void
    let onTurnOff: () -> Void
    let onNewLink: () -> Void
    let onCopy: () -> Void
    let onClose: () -> Void

    /// A device is connected, so the code is put away; this brings it back.
    @State private var isLinkShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("Show answers on another device")
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                PanelIconButton(symbol: "xmark", help: "Close", action: onClose)
            }

            switch phase {
            case .off: offContent
            case .starting: startingContent
            case .on: onContent
            }

            honestNote
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Opaque: it sits over the answer, and text read through it would be unreadable.
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show answers on another device")
    }

    // MARK: Off

    @ViewBuilder
    private var offContent: some View {
        Text("Read the answers on a phone or tablet on the same Wi-Fi, instead of on this screen.")
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if let problem {
            NoticeBanner(text: problem.message)
        }
        PillButton(title: "Turn on", symbol: "wifi", isProminent: true, action: onTurnOn)
            .disabled(!canTurnOn)
            .opacity(canTurnOn ? 1 : 0.5)
        if !canTurnOn {
            Text("It can be turned on while a meeting is recording.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    private var startingContent: some View {
        HStack(spacing: 7) {
            ProgressView().controlSize(.small).scaleEffect(0.8)
            Text("Starting…")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            PillButton(title: "Cancel", tint: .secondary, action: onTurnOff)
        }
    }

    // MARK: On

    @ViewBuilder
    private var onContent: some View {
        if let url {
            let showsLink = readers == 0 || isLinkShown
            if showsLink {
                Text("Scan the code with the phone's camera, or type the address. The phone has to be on the same Wi-Fi as this Mac.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center, spacing: 12) {
                    codeImage(for: url)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(url)
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        PillButton(title: "Copy link", symbol: "doc.on.doc", tint: .secondary, action: onCopy)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 8) {
                    Text("The code is put away while a device is connected.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    PillButton(title: "Show code", symbol: "qrcode", tint: .secondary) { isLinkShown = true }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: readers == 0 ? "iphone.slash" : "iphone")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(RemoteLink.readers(readers))
                    .font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 4)
                PillButton(title: "New link", symbol: "arrow.triangle.2.circlepath", tint: .secondary, action: onNewLink)
                    .help("Replaces the link. The old one stops working and everyone reading is let go.")
                PillButton(title: "Turn off", symbol: "stop.fill", tint: .secondary, action: onTurnOff)
            }
            if readers == 0 {
                Text("If the phone cannot connect, check that it is on the same Wi-Fi, and that macOS allowed TaskBar to accept incoming connections.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Close this card before you share your screen: the code and the address on it open the answers.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func codeImage(for url: String) -> some View {
        if let image = QRCode.image(for: url, side: 132) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .frame(width: 132, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                .accessibilityLabel("QR code for the address")
        } else {
            Text("The code could not be drawn. Type the address instead.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 132)
        }
    }

    // MARK: What it is

    private var honestNote: some View {
        Text("This is plain HTTP on your local network. Anyone on the same network who has the link can read the answers, so do not use it on a network you do not trust. "
            + "It sends the answers and the questions they answer, which can be words someone said in the meeting, and only until the meeting ends or you turn it off. The device can read; it cannot ask.")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// `RemoteAnswersCard` wired to the remote view and the panel: the one the panel puts on screen.
struct RemoteAnswersDetails: View {
    @Environment(MeetingRemoteViewModel.self) private var remote
    @Environment(MeetingPanelModel.self) private var panel

    var body: some View {
        RemoteAnswersCard(
            phase: remote.phase,
            url: remote.url,
            readers: remote.readers,
            problem: remote.problem,
            canTurnOn: remote.isAvailable,
            onTurnOn: remote.turnOn,
            onTurnOff: remote.turnOff,
            onNewLink: remote.newLink,
            onCopy: remote.copyLink,
            onClose: { panel.isShowingRemoteDetails = false }
        )
    }
}

/// One quiet line for the places outside the panel (the Meetings tab's live card): the listener keeps
/// running while the panel is hidden, and nothing else on screen would say so. Only there while the
/// remote view is on.
struct RemoteViewReminder: View {
    @Environment(MeetingRemoteViewModel.self) private var remote

    var body: some View {
        if remote.isOn {
            HStack(spacing: 5) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("Answers can be read on another device \u{00B7}")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button(action: remote.turnOff) {
                    Text("Turn off")
                        .font(.system(size: 11, weight: .medium))
                        .underline()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close the link: nobody can read the answers on another device any more")
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The header's reminder that the answers are being shown somewhere else, which a click turns into the
/// card. Only there while the remote view is on: it is easy to forget a link that is open.
struct RemoteViewChip: View {
    @Environment(MeetingRemoteViewModel.self) private var remote
    @Environment(MeetingPanelModel.self) private var panel

    var body: some View {
        if remote.isOn {
            let words = remote.readers == 0
                ? "Answers can be read on another device. No device is connected."
                : "Answers are being read on \(remote.readers == 1 ? "another device" : "\(remote.readers) other devices")."
            Button {
                panel.showRemoteDetails()
            } label: {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(words) Click for the link.")
            .accessibilityLabel(words)
        }
    }
}
