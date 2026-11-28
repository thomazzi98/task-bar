import Foundation

/// Wording of the panel's tooltips and one-time lines, some of which depends on what the person
/// set in Settings.
public enum PanelHint {
    /// "Hide (⌃⌥M). Recording continues.", where the parenthesis names the hide shortcut as the
    /// person has it. With the shortcut cleared there is nothing to name, and it is left out: a key
    /// that is not bound is not worth a hint.
    public static func hide(shortcut: String?) -> String {
        let shortcut = shortcut?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return shortcut.isEmpty ? "Hide. Recording continues." : "Hide (\(shortcut)). Recording continues."
    }

    /// The line shown once, on the first recording with a single display. It says what sharing the
    /// whole screen does and what to do instead; the shortcut is left out when none is bound.
    public static func oneDisplay(hideShortcut: String?) -> String {
        let shortcut = hideShortcut?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hide = shortcut.isEmpty ? "hide it" : "hide it with \(shortcut)"
        return "One display: sharing your entire screen can show this panel. Share a window instead, or \(hide)."
    }

    /// The line shown once, on the first live panel, about the letters on the keys. Every meeting
    /// key shares its modifiers, so they are named once here and the caps carry only the letter.
    /// `modifiers` is how the configured shortcuts draw them, such as "⌃⌥". Nil when the shortcuts
    /// have no modifiers in common to name.
    public static func keys(modifiers: String?) -> String? {
        let modifiers = modifiers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return modifiers.isEmpty ? nil : "Hold \(modifiers) with these letters, from any app."
    }

    /// The modifier symbols every one of `displays` (such as "⌃⌥A") starts with, in the order
    /// they are drawn; empty when there are none or they differ. A key label is never a modifier
    /// symbol, so the prefix is what comes before the first character that is not one.
    public static func commonModifiers(of displays: [String]) -> String {
        let symbols: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        let prefixes = displays.map { String($0.prefix { symbols.contains($0) }) }
        guard let first = prefixes.first, prefixes.allSatisfy({ $0 == first }) else { return "" }
        return first
    }
}
