import AppKit
import SwiftUI

/// Three bars that rise with a source's level: the two meters of the panel's header.
struct LevelMeterView: View {
    let level: Float
    /// The source is silent when it should not be: drawn amber.
    var isWarning = false
    let label: String

    /// The level at which each bar lights up, left to right.
    private static let thresholds: [Float] = [0.04, 0.3, 0.6]
    private static let heights: [CGFloat] = [6, 10, 14]

    var body: some View {
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(level > Self.thresholds[index] ? lit : Color.primary.opacity(0.18))
                    .frame(width: 3, height: Self.heights[index])
            }
        }
        .frame(height: 14, alignment: .bottom)
        .animation(.easeOut(duration: 0.1), value: level)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(isWarning ? "Nothing heard" : level > Self.thresholds[0] ? "Sound" : "Quiet")
    }

    private var lit: Color {
        isWarning ? .orange : Color.primary.opacity(0.75)
    }
}

/// A letter on a small key, as a hint for a shortcut. Only the letter is shown, because every
/// meeting key shares the same modifiers; the tooltip of the control has the whole combination.
struct KeyCap: View {
    let label: String
    /// Smaller, for the compact strip, where every point of the row counts.
    var isSmall = false

    var body: some View {
        Text(label.uppercased())
            .font(.system(size: isSmall ? 9 : 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .frame(minWidth: isSmall ? 13 : 15, minHeight: isSmall ? 13 : 15)
            .padding(.horizontal, isSmall ? 0 : 1)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.10)))
            .accessibilityHidden(true)
    }
}

/// A region that moves the window when it is dragged. The panel is borderless, so the header
/// has to say where the title bar would be.
struct PanelDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragView()
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
