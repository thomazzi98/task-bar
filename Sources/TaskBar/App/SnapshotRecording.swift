import AppKit
import SwiftUI
import TaskBarCore

/// The scenes of the screen recorder's picker: the control bar, and the overlay over a made-up
/// desktop with two displays and a few drawn windows, one scene per mode.
///
/// The overlay is the real `CapturePickerOverlayView` driven by a real `CaptureSelection`, through
/// the events a person would cause, so what is rendered is what the picker draws. The desktop is
/// invented: the real screen is never read.
@MainActor
enum SnapshotRecording {
    enum Scene {
        /// The control bar alone, with a note.
        case bar
        case display
        case window
        /// Region mode before anything is drawn, with the microphone off.
        case region
        case regionSelected
        /// The countdown's number, in the middle of a made-up display.
        case countdown

        var size: CGSize {
            switch self {
            case .countdown: CGSize(width: 320, height: 200)
            case .bar: CGSize(width: 548, height: 150)
            default: CGSize(width: 960, height: 600)
            }
        }
    }

    // MARK: A made-up desktop

    private static let laptop = CaptureDisplay(id: 1, name: "Built-in Display", frame: CGRect(x: 0, y: 0, width: 600, height: 375), scale: 2)
    private static let monitor = CaptureDisplay(id: 2, name: "LG Monitor", frame: CGRect(x: 616, y: 88, width: 320, height: 200), scale: 1)

    /// Front to back, as the real window list is.
    private static let windows = [
        CaptureWindow(id: 1, frame: CGRect(x: 214, y: 92, width: 330, height: 190), appName: "Editor"),
        CaptureWindow(id: 2, frame: CGRect(x: 42, y: 52, width: 372, height: 232), appName: "Browser"),
        CaptureWindow(id: 3, frame: CGRect(x: 410, y: 34, width: 160, height: 120), appName: "Chat"),
        CaptureWindow(id: 4, frame: CGRect(x: 650, y: 126, width: 240, height: 120), appName: "Terminal")
    ]

    private static let candidates = CaptureCandidates(displays: [laptop, monitor], windows: windows)

    /// Where the made-up displays sit on the canvas, which is not the capture space: the picture is
    /// centred, and the capture space starts at the primary display.
    private static let canvasOffset = CGPoint(x: 12, y: 112)

    private static func selection(for scene: Scene) -> (selection: CaptureSelection, note: String?) {
        func start(_ mode: CaptureSelection.Mode, pointer: CGPoint) -> CaptureSelection {
            CaptureSelection(candidates: candidates, memory: .init(mode: mode), pointer: pointer)
        }
        switch scene {
        case .countdown:
            return (start(.display, pointer: CGPoint(x: 300, y: 200)), nil)
        case .bar:
            var selection = start(.window, pointer: CGPoint(x: 90, y: 120))
            selection.toggleSystemAudio()
            return (selection, "This recording will be saved with the meeting in progress.")
        case .display:
            return (start(.display, pointer: CGPoint(x: 300, y: 200)), nil)
        case .window:
            // On the part of the browser that shows, with the editor over the rest of it.
            return (start(.window, pointer: CGPoint(x: 90, y: 120)), nil)
        case .region:
            var selection = start(.region, pointer: CGPoint(x: 300, y: 200))
            selection.toggleMicrophone()
            return (selection, nil)
        case .regionSelected:
            var selection = start(.region, pointer: CGPoint(x: 300, y: 200))
            selection.mouseDown(at: CGPoint(x: 96, y: 44))
            selection.mouseDragged(to: CGPoint(x: 300, y: 120))
            selection.mouseDragged(to: CGPoint(x: 444, y: 188))
            _ = selection.mouseUp(at: CGPoint(x: 444, y: 188))
            return (selection, "This recording will be saved with the meeting in progress.")
        }
    }

    static func view(for scene: Scene) -> some View {
        let (selection, note) = selection(for: scene)
        let model = CapturePickerModel(selection: selection, note: note)
        return SnapshotPickerScene(scene: scene, model: model)
    }

    // MARK: Building the canvas

    private struct SnapshotPickerScene: NSViewRepresentable {
        let scene: Scene
        let model: CapturePickerModel

        func makeNSView(context: Context) -> NSView {
            let canvas = SnapshotCanvas(frame: NSRect(origin: .zero, size: scene.size))
            if scene == .countdown {
                // The display the number counts on, with one drawn window on it; the real screen is never read.
                let display = CaptureDisplay(id: 3, name: "Display", frame: CGRect(origin: .zero, size: scene.size), scale: 2)
                let desktop = NSHostingView(rootView: SyntheticDesktop(display: display, windows: [
                    CaptureWindow(id: 1, frame: CGRect(x: 30, y: 40, width: 220, height: 130), appName: "Browser")
                ]))
                desktop.frame = NSRect(origin: .zero, size: scene.size)
                canvas.addSubview(desktop)
                let countdownModel = RecordingCountdownModel()
                countdownModel.remaining = 3
                let badge = NSHostingView(rootView: RecordingCountdownBadge(model: countdownModel))
                let side = RecordingCountdownController.side
                badge.frame = NSRect(x: (scene.size.width - side) / 2, y: (scene.size.height - side) / 2, width: side, height: side)
                canvas.addSubview(badge)
                return canvas
            }
            if scene == .bar {
                let bar = paddedBar(model: model)
                bar.frame.origin = CGPoint(x: (scene.size.width - bar.frame.width) / 2, y: (scene.size.height - bar.frame.height) / 2)
                canvas.addSubview(bar)
                return canvas
            }

            for display in candidates.displays {
                let origin = CGPoint(x: display.frame.minX + canvasOffset.x, y: display.frame.minY + canvasOffset.y)
                let desktop = NSHostingView(rootView: SyntheticDesktop(display: display, windows: windows.filter { display.frame.intersects($0.frame) }))
                desktop.frame = NSRect(origin: origin, size: display.frame.size)
                canvas.addSubview(desktop)

                let overlay = CapturePickerOverlayView(display: display, model: model)
                overlay.frame = desktop.frame
                canvas.addSubview(overlay)

                if display.id == laptop.id {
                    // The same place the picker puts it: above a Dock 56 points tall.
                    let bar = paddedBar(model: model)
                    let padding = Self.barPadding
                    let inner = CGSize(width: bar.frame.width - 2 * padding, height: bar.frame.height - 2 * padding)
                    let frame = CapturePickerLayout.barFrame(size: inner, displaySize: display.frame.size, bottomInset: 56)
                    bar.frame.origin = CGPoint(x: origin.x + frame.minX - padding, y: origin.y + frame.minY - padding)
                    canvas.addSubview(bar)
                }
            }
            return canvas
        }

        func updateNSView(_ nsView: NSView, context: Context) {}

        /// The bar with room around it for its shadow, which a view cannot draw outside its bounds.
        private static let barPadding: CGFloat = 24

        private func paddedBar(model: CapturePickerModel) -> NSView {
            let hosting = NSHostingView(rootView: CapturePickerBar(model: model, drawsOwnBackground: true).padding(Self.barPadding))
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            return hosting
        }
    }

    /// The desk the displays stand on.
    private final class SnapshotCanvas: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.underPageBackgroundColor.setFill()
            bounds.fill()
        }
    }

    private struct SyntheticDesktop: View {
        let display: CaptureDisplay
        let windows: [CaptureWindow]
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            ZStack(alignment: .topLeading) {
                // Flat, not a gradient: the pictures are committed, and a gradient makes each of them
                // several times larger without making anything easier to read.
                (scheme == .dark ? Color(red: 0.13, green: 0.15, blue: 0.27) : Color(red: 0.66, green: 0.77, blue: 0.93))
                // Back to front.
                ForEach(Array(windows.reversed()), id: \.id) { window in
                    FakeWindow(window: window, origin: display.frame.origin, scheme: scheme)
                }
                // The menu bar, and on the main display the Dock the control bar sits above.
                Rectangle().fill(Color.black.opacity(scheme == .dark ? 0.35 : 0.18)).frame(height: 14)
            }
            .overlay(alignment: .bottom) {
                if display.id == 1 { dock.padding(.bottom, 6) }
            }
            .frame(width: display.frame.width, height: display.frame.height, alignment: .topLeading)
            .clipped()
        }

        private var dock: some View {
            HStack(spacing: 7) {
                ForEach(0..<7, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill([Color.blue, .orange, .green, .pink, .indigo, .teal, .gray][index].opacity(0.85))
                        .frame(width: 26, height: 26)
                }
            }
            .padding(8)
            .background(Capsule().fill(Color.white.opacity(scheme == .dark ? 0.14 : 0.35)))
        }
    }

    private struct FakeWindow: View {
        let window: CaptureWindow
        let origin: CGPoint
        let scheme: ColorScheme

        var body: some View {
            let frame = window.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            let isDark = scheme == .dark
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { colour in
                        Circle().fill(colour.opacity(0.75)).frame(width: 7, height: 7)
                    }
                    Spacer()
                    Text(window.appName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isDark ? Color.white.opacity(0.6) : Color.black.opacity(0.55))
                    Spacer()
                    Color.clear.frame(width: 29, height: 7)
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(isDark ? Color(white: 0.20) : Color(white: 0.90))

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(0..<7, id: \.self) { line in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                            .frame(width: CGFloat([0.8, 0.55, 0.7, 0.4, 0.65, 0.5, 0.3][line]) * (frame.width - 28), height: 5)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: frame.width, height: frame.height)
            .background(isDark ? Color(white: 0.13) : Color(white: 0.98))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.black.opacity(0.3), lineWidth: 0.5))
            .position(x: frame.midX, y: frame.midY)
        }
    }
}
