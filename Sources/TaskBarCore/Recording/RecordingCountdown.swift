import CoreGraphics
import Foundation

/// How long a number counts down after the picker closes and before the recorder starts: Settings >
/// Screen recording > Count down before recording.
///
/// Off is the default, because the person asked for nothing to be on screen. Only a few lengths are
/// offered: a countdown is there to let a person get their hands off the mouse and the window they
/// chose in order, and more than five seconds is waiting.
public enum RecordingCountdown: Int, CaseIterable, Sendable {
    case off = 0
    case threeSeconds = 3
    case fiveSeconds = 5

    /// Any stored number that is not one of the lengths is Off, so that a settings file written by
    /// another version, or by hand, never makes a recording wait for an odd time.
    public init(stored: Int) {
        self = Self(rawValue: stored) ?? .off
    }

    public var isOn: Bool { self != .off }

    /// The numbers shown, in order: `[3, 2, 1]`. Each is on screen for a second.
    public var steps: [Int] {
        guard isOn else { return [] }
        return Array((1...rawValue).reversed())
    }

    /// What Settings calls it.
    public var label: String {
        switch self {
        case .off: "Off"
        case .threeSeconds: "3 s"
        case .fiveSeconds: "5 s"
        }
    }

    /// The caption under the setting: what happens, and that it is not recorded.
    public static let settingsCaption = "A small number counts down in the middle of the display you chose, and is gone before the first picture. Esc or the shortcut cancels it. A recording that starts with a meeting does not count down."

    /// What the card says while it counts.
    public static func title(remaining: Int) -> String { "Recording starts in \(remaining)" }
    public static let hint = "Esc or the shortcut cancels."
    public static let cardCancelHelp = "Give up the recording before it starts"

    /// The window's own label for a screen reader: the number, and what it is for.
    public static func accessibilityLabel(remaining: Int) -> String {
        "Screen recording starts in \(remaining)"
    }

    /// How long after the number is gone the recorder waits to start, so that the window server has
    /// taken the window off the display before the first picture can be captured.
    public static let settleSeconds = 0.15

    /// The display the number counts on: the one that is recorded, and for a window the one that holds
    /// most of it. `windowFrame` is in the capture coordinate space, like the displays. Nil when there
    /// is no display to choose from.
    public static func display(
        for target: CaptureTarget, windowFrame: CGRect?, in displays: [CaptureDisplay]
    ) -> CaptureDisplay? {
        switch target {
        case .display(let id), .region(let id, _):
            return displays.first { $0.id == id } ?? displays.first
        case .window:
            guard let frame = windowFrame, !frame.isEmpty else { return displays.first }
            let overlaps = displays.map { display -> (CaptureDisplay, CGFloat) in
                let shared = display.frame.intersection(frame)
                return (display, shared.isNull ? 0 : shared.width * shared.height)
            }
            if let best = overlaps.max(by: { $0.1 < $1.1 }), best.1 > 0 { return best.0 }
            // Entirely off every display: the nearest one to its centre.
            return ScreenCoordinates.display(at: CGPoint(x: frame.midX, y: frame.midY), in: displays)
        }
    }
}
