import AppKit
import SwiftUI
import TaskBarCore

/// What sharing the screen would show, and the button that finds out on this Mac. Drawn over the
/// panel from its header's exposure chip.
///
/// It takes its state as plain values, so a snapshot can draw any of them. The words follow one
/// rule: say what a capture contains, never that anything is out of sight.
struct ExposureCard: View {
    let exposure: ShareExposure
    /// The panel's hide shortcut as the person has set it, or nil when there is none.
    let hideShortcut: String?
    let state: ScreenShareGuard.State
    let onCheck: () -> Void
    let onOpenPrivacySettings: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: exposure.tone == .amber ? "exclamationmark.triangle.fill" : "display")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(exposure.tone == .amber ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                Text(exposure.text)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                PanelIconButton(symbol: "xmark", help: "Close", action: onClose)
            }

            Text(exposure.tooltip(hideShortcut: hideShortcut))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                PillButton(title: checkButtonTitle, symbol: "display", isProminent: false, action: onCheck)
                    .disabled(isRunning)
                    .opacity(isRunning ? 0.5 : 1)
                if isRunning {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text("Capturing this display…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            result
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
        .accessibilityLabel("Screen sharing")
    }

    @ViewBuilder
    private var result: some View {
        switch state {
        case .idle, .running:
            EmptyView()
        case .failed(let message, let offersPrivacySettings):
            NoticeBanner(text: message)
            if offersPrivacySettings {
                PillButton(title: "Open Privacy Settings", symbol: "gearshape", action: onOpenPrivacySettings)
            }
        case .finished(let report):
            VStack(alignment: .leading, spacing: 7) {
                CaptureThumbnail(image: report.thumbnail, outline: report.outline, outcome: report.outcome, displayName: report.displayName)
                Text(report.sentence)
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    private var checkButtonTitle: String {
        if case .finished = state { return "Check again" }
        return "Check what a full-screen share shows"
    }
}

/// The capture, small, with the panel's rectangle drawn on it. Solid where the panel was in the
/// capture, dashed where it would have been.
struct CaptureThumbnail: View {
    let image: NSImage
    /// The panel, as fractions of the image with the origin at the top-left.
    let outline: CGRect
    let outcome: ShareCheck.Outcome
    let displayName: String

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(image.size, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    Rectangle()
                        .strokeBorder(
                            outcome == .panelAppears ? Color.accentColor : Color.secondary,
                            style: StrokeStyle(lineWidth: 2, dash: outcome == .panelAppears ? [] : [4, 3])
                        )
                        .frame(width: outline.width * proxy.size.width, height: outline.height * proxy.size.height)
                        .offset(x: outline.minX * proxy.size.width, y: outline.minY * proxy.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
            .accessibilityElement()
            .accessibilityLabel("Capture of \(displayName), with the panel's position outlined")
    }
}

/// `ExposureCard` wired to the share check and the panel: the one the panel puts on screen.
struct ExposureDetails: View {
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(ScreenShareGuard.self) private var shareGuard
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        ExposureCard(
            exposure: panel.exposure,
            hideShortcut: settings.meetingPanelShortcut?.display,
            state: shareGuard.state,
            onCheck: shareGuard.runCheck,
            onOpenPrivacySettings: { Opener.openSystemSettings(pane: PrivacyPane.screenRecording) },
            onClose: { panel.isShowingExposureDetails = false }
        )
    }
}
