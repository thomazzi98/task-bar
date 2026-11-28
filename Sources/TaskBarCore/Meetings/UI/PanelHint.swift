import Foundation

/// Wording of the panel's tooltips that depends on what the person set in Settings.
public enum PanelHint {
    /// "Hide (⌃⌥M). Recording continues.", where the parenthesis names the hide shortcut as the
    /// person has it. With the shortcut cleared there is nothing to name, and it is left out: a key
    /// that is not bound is not worth a hint.
    public static func hide(shortcut: String?) -> String {
        let shortcut = shortcut?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return shortcut.isEmpty ? "Hide. Recording continues." : "Hide (\(shortcut)). Recording continues."
    }
}
