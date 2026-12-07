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
    private let advice: String
    /// The advice ends with a way to hide the panel, which depends on the shortcut the person has.
    private let suggestsHiding: Bool

    /// - Parameters:
    ///   - displayCount: Connected displays.
    ///   - isMirrored: Displays show the same picture, so the panel appears on all of them.
    ///   - displayName: The name of the display the panel is on, such as "Built-in Display".
    public init(displayCount: Int, isMirrored: Bool, displayName: String) {
        if isMirrored {
            text = "Displays are mirrored"
            tone = .amber
            advice = "The panel appears on every mirrored display."
            suggestsHiding = false
        } else if displayCount >= 2 {
            let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            text = "On \(name.isEmpty ? "this display" : name)"
            tone = .neutral
            advice = "Sharing another display or a single window does not show this panel. Sharing this display can."
            suggestsHiding = false
        } else {
            text = "Can be visible if you share your whole screen"
            tone = .amber
            advice = "Share a window or a tab instead of the entire screen"
            suggestsHiding = true
        }
    }

    /// The sentence under the headline. Where it suggests hiding the panel it names the shortcut
    /// the person has set (`hideShortcut`, as it is drawn, such as "⌃⌥M"), and without one it says
    /// only that the panel can be hidden: it never names a key that is not bound.
    public func tooltip(hideShortcut: String?) -> String {
        guard suggestsHiding else { return advice }
        let shortcut = hideShortcut?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return shortcut.isEmpty ? "\(advice), or hide the panel." : "\(advice), or hide the panel with \(shortcut)."
    }
}
