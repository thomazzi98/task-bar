import Foundation

/// What the panel's header says about screen sharing, from facts that need no permission.
///
/// The panel is a normal window, so it shows up when someone shares the display it is on. This
/// type only describes that situation honestly; it never claims the panel is hidden.
public struct ShareExposure: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case neutral
        case amber
    }

    public var text: String
    public var tone: Tone
    public var tooltip: String

    /// - Parameters:
    ///   - displayCount: Connected displays.
    ///   - isMirrored: Displays show the same picture, so the panel appears on all of them.
    ///   - displayName: The name of the display the panel is on, such as "Built-in Display".
    public init(displayCount: Int, isMirrored: Bool, displayName: String) {
        if isMirrored {
            text = "Displays are mirrored"
            tone = .amber
            tooltip = "The panel appears on every mirrored display."
        } else if displayCount >= 2 {
            let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            text = "On \(name.isEmpty ? "this display" : name)"
            tone = .neutral
            tooltip = "Sharing another display or a single window does not show this panel. Sharing this display does."
        } else {
            text = "Visible if you share your whole screen"
            tone = .amber
            tooltip = "Share a window or a tab instead of the entire screen, or hide the panel with ⌃⌥M."
        }
    }
}
