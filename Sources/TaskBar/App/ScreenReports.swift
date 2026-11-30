import AppKit
import SwiftUI
import TaskBarCore

/// The two developer commands that touch the screen: `--screen-capture-check` takes the
/// screenshot the assistant would get, `--share-check` runs the check behind the panel's exposure
/// chip. Both need the bundled app, so that the Screen Recording prompt names TaskBar and not the
/// terminal, and both need Screen Recording to be allowed.
enum ScreenCommand: Sendable {
    case captureCheck(out: URL?)
    case shareCheck
    /// Shows the recorder's picker. It needs neither the bundle nor Screen Recording.
    case pick(autoCancel: Double?)
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI.
    case usageError(String)

    static let flags = ["--screen-capture-check", "--share-check", "--screen-pick"]

    static func parse(_ name: String, options: [String]) -> ScreenCommand {
        switch name {
        case "--screen-capture-check":
            guard let index = options.firstIndex(of: "--out") else { return .captureCheck(out: nil) }
            guard options.indices.contains(index + 1), !options[index + 1].hasPrefix("--") else {
                return .usageError("--out needs a file name, such as --out shot.jpg.")
            }
            return .captureCheck(out: URL(fileURLWithPath: options[index + 1]))
        case "--share-check":
            return .shareCheck
        case "--screen-pick":
            guard let index = options.firstIndex(of: "--auto-cancel") else { return .pick(autoCancel: nil) }
            guard options.indices.contains(index + 1), let seconds = Double(options[index + 1]), seconds > 0, seconds <= 3600 else {
                return .usageError("--auto-cancel needs a number of seconds, such as --auto-cancel 2.")
            }
            return .pick(autoCancel: seconds)
        default:
            return .usageError("unknown command \(name).")
        }
    }
}

extension DeveloperCommand {
    /// `--share-check` puts a window on screen for a moment, which a process that is not allowed
    /// windows cannot do.
    var needsWindowServer: Bool {
        if case .screen(.shareCheck) = self { return true }
        if case .screen(.pick) = self { return true }
        // The stop icon is a window of the menu bar.
        if case .screenFlow = self { return true }
        if case .screenRecording(let command) = self, command.needsWindowServer { return true }
        if case .meetingRemote(let command) = self, command.needsWindowServer { return true }
        // The text fields are drawn in a panel kept off the screen.
        if case .dictation(.fields) = self { return true }
        return false
    }
}

/// The output of the screen commands: what was captured, with the numbers behind it.
@MainActor
enum ScreenReports {
    static func run(_ command: ScreenCommand) async throws {
        switch command {
        case .captureCheck(let out): try await captureCheck(out: out)
        case .shareCheck: try await shareCheck()
        case .pick(let autoCancel): try await pick(autoCancel: autoCancel)
        case .usageError(let message): throw DeveloperUsageError(message: message)
        }
    }

    // MARK: --screen-capture-check

    /// Reports the permission, captures once as the Screen action does, and prints what came out.
    static func captureCheck(out: URL?) async throws {
        try requireBundle("--screen-capture-check")
        print("screen recording:  \(ScreenCapturer.isPermitted ? "allowed" : "not allowed")")
        let capture = try await capturingOrExplaining { try await ScreenCapturer.captureForAssistant(prompting: true) }

        print("display:           \(capture.displayName) (id \(capture.displayID), chosen for its \(describe(capture.reason)))")
        print("excluded:          TaskBar's own windows (the popover and the meeting panel)")
        print("image:             \(capture.pixelWidth) x \(capture.pixelHeight) px")
        print("jpeg:              \(capture.jpeg.count) bytes (\(String(format: "%.2f", Double(capture.jpeg.count) / 1_000_000)) MB), quality \(capture.quality)")
        let fits = max(capture.pixelWidth, capture.pixelHeight) <= JPEGBudget.maximumLongEdge && capture.jpeg.count <= JPEGBudget.maximumBytes
        print("within limits:     \(fits ? "yes" : "NO") (long edge at most \(JPEGBudget.maximumLongEdge) px, under \(JPEGBudget.maximumBytes) bytes)")
        if let out {
            try capture.jpeg.write(to: out, options: .atomic)
            print("saved:             \(out.path)")
        }
    }

    // MARK: --share-check

    /// Puts a panel of the app's own kind on the main display, with the setting the real panel
    /// uses, and runs the share check on it. Then once more with that setting changed, as a
    /// control: if both runs say the same thing, the check says nothing about the setting.
    static func shareCheck() async throws {
        try requireBundle("--share-check")
        print("screen recording:  \(ScreenCapturer.isPermitted ? "allowed" : "not allowed")")
        try await capturingOrExplaining { try ScreenCapturer.requestAccessIfNeeded() }

        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw DeveloperUsageError(message: "There is no display.")
        }
        let panel = MeetingPanel(contentSize: PanelPlacement.defaultSize)
        panel.setContent(ShareCheckProbe())
        let size = PanelPlacement.defaultSize
        let visible = screen.visibleFrame
        panel.setFrame(
            NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 40, width: size.width, height: size.height),
            display: true
        )
        defer { panel.orderOut(nil) }

        print("")
        try await run(panel, label: "the panel as the app makes it", sharingType: panel.sharingType)
        print("")
        try await run(panel, label: "control: the same window with sharingType readOnly", sharingType: .readOnly)
        print("")
        print("If the first run says the panel appears, capture by this Mac's own API ignores sharingType none.")
        print("If the control run also says it is absent, the check could not see a window at all: do not trust it.")
    }

    private static func run(_ panel: MeetingPanel, label: String, sharingType: NSWindow.SharingType) async throws {
        panel.sharingType = sharingType
        panel.orderFrontRegardless()
        // The window server composes the window on its own schedule.
        try await Task.sleep(for: .seconds(0.7))

        let measured = try await capturingOrExplaining { try await ScreenShareGuard.measure(window: panel) }
        let report = measured.report
        print("== \(label)")
        print("sharingType:       \(describe(sharingType))")
        print("display:           \(report.displayName) (id \(measured.displayID)), capture \(measured.pixelWidth) x \(measured.pixelHeight) px in \(String(format: "%.2f", measured.captureSeconds)) s")
        print("panel frame:       x \(Int(panel.frame.minX)) y \(Int(panel.frame.minY)) w \(Int(panel.frame.width)) h \(Int(panel.frame.height)) points")
        print("panel region:      x \(measured.panelRect.x) y \(measured.panelRect.y) w \(measured.panelRect.width) h \(measured.panelRect.height) px")
        print("listed by ScreenCaptureKit: \(report.panelWasListed ? "yes" : "no")")
        print("changed in panel region:    \(String(format: "%.3f", report.measurement.panelChanged))")
        print("changed elsewhere:          \(String(format: "%.3f", report.measurement.backgroundChanged))")
        print("verdict:           \(describe(report.outcome))")
        print(report.sentence)
    }

    // MARK: --screen-pick

    /// Shows the real picker on every display, and prints how it was set up and what came out of it.
    /// For a person to try; `autoCancel` closes it by itself after that many seconds, which is how
    /// it is checked without anyone at the keyboard. Window titles are never read, let alone printed.
    static func pick(autoCancel: Double?) async throws {
        let candidates = CaptureCatalog.candidates()
        print("displays:          \(candidates.displays.count)")
        for display in candidates.displays {
            print("  \(display.name) (id \(display.id)): \(describe(display.frame)) points at \(Int(display.scale))x")
        }
        print("windows offered:   \(candidates.windows.count) (ordinary windows of other applications, on screen now)")

        let controller = CapturePickerController()
        let request = CapturePickerController.Request(note: "Developer check: nothing is recorded.")
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<(CaptureChoice?, CaptureSelection.Memory), Never>) in
            let shown = controller.present(request) { choice, memory in continuation.resume(returning: (choice, memory)) }
            print("overlay windows:   \(controller.overlayFrames.count)\(shown ? "" : " (the picker was already open)")")
            for frame in controller.overlayFrames { print("  frame \(describe(frame)) points, AppKit coordinates") }
            if let autoCancel {
                print("closing by itself after \(autoCancel) s")
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(autoCancel))
                    controller.cancel()
                }
            }
        }

        let (choice, memory) = result
        guard let choice else {
            print("result:            cancelled")
            print("memory:            \(describe(memory))")
            return
        }
        print("result:            chosen")
        print("target:            \(describe(choice.target))")
        print("name:              \(choice.name)")
        print("microphone:        \(choice.capturesMicrophone ? "on" : "off")")
        print("mac audio:         \(choice.capturesSystemAudio ? "on" : "off")")
        print("memory:            \(describe(memory))")
        print("overlay gone:      \(controller.isPresented ? "NO" : "yes")")
    }

    private static func describe(_ frame: CGRect) -> String {
        "x \(Int(frame.minX)) y \(Int(frame.minY)) w \(Int(frame.width)) h \(Int(frame.height))"
    }

    private static func describe(_ target: CaptureTarget) -> String {
        switch target {
        case .display(let id): "display \(id)"
        case .window(let id): "window \(id)"
        case .region(let displayID, let rect): "region of display \(displayID), \(describe(rect)) points from its top-left corner"
        }
    }

    private static func describe(_ memory: CaptureSelection.Memory) -> String {
        let region = memory.region.map { "region of display \($0.displayID), \(describe($0.rect))" } ?? "no region"
        return "mode \(memory.mode.rawValue), \(region)"
    }

    // MARK: Shared

    private static func requireBundle(_ flag: String) throws {
        guard AppBundle.isBundled else {
            throw DeveloperUsageError(
                message: "\(flag) needs the bundled app, so that the Screen Recording prompt names TaskBar and not the terminal. Build it with scripts/build.sh, then run: open -W -n dist/TaskBar.app --stdout out.txt --stderr err.txt --args \(flag)"
            )
        }
    }

    /// Runs a capture and, when Screen Recording is off, says how to switch it on instead of
    /// only that it failed.
    private static func capturingOrExplaining<Value>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let failure as ScreenCaptureFailure where failure == .notPermitted {
            print("Turn TaskBar on under System Settings > Privacy & Security > Screen & System Audio Recording.")
            print("macOS then asks to quit and reopen the app. Run this again after that.")
            throw failure
        }
    }

    private static func describe(_ reason: DisplayChoice.Reason) -> String {
        switch reason {
        case .frontmostWindow: "frontmost window"
        case .pointer: "pointer"
        case .mainDisplay: "main display, as a fallback"
        }
    }

    private static func describe(_ type: NSWindow.SharingType) -> String {
        switch type {
        case .none: "none"
        case .readOnly: "readOnly"
        case .readWrite: "readWrite"
        @unknown default: "unknown"
        }
    }

    private static func describe(_ outcome: ShareCheck.Outcome) -> String {
        switch outcome {
        case .panelAppears: "panelAppears"
        case .panelAbsent: "panelAbsent"
        case .inconclusive: "inconclusive"
        }
    }
}

/// What the check's stand-in window shows: loud and unlike any desktop, so a capture that includes
/// it differs from one that does not.
private struct ShareCheckProbe: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.pink, .orange, .yellow], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text("TaskBar share check")
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(.white)
        }
    }
}
