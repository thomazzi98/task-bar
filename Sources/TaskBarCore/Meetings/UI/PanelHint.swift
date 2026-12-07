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

/// Which of the lines the live panel says once are due, and which have been seen.
///
/// A line is seen when the panel actually drew it, not when a recording started: the compact strip
/// has room for one notice, so the line about the keys must wait behind the one about sharing the
/// screen instead of being marked as told without anyone having read it. A hint that was dismissed
/// without being shown does not exist, so one never seen is offered again on the next recording.
public struct OneTimeHints: Equatable, Sendable {
    public enum Hint: String, CaseIterable, Sendable {
        /// On a single display, sharing the whole screen can show the panel.
        case sharing
        /// What the letters on the keys mean.
        case keys
    }

    /// Seen at some time, on any recording. This is what is kept in the preferences.
    public private(set) var seen: Set<Hint>
    /// Due on the recording that is running and not dismissed yet. Whether one is on screen is for
    /// the panel to say, with `didDisplay`.
    public private(set) var pending: Set<Hint> = []

    public init(seen: Set<Hint> = []) {
        self.seen = seen
    }

    /// A recording started: the hints that are due on it. The sharing hint is for a single display,
    /// where sharing the whole screen shows the panel with nowhere else to put it.
    public mutating func recordingDidStart(displayCount: Int) {
        pending = []
        if displayCount < 2, !seen.contains(.sharing) { pending.insert(.sharing) }
        if !seen.contains(.keys) { pending.insert(.keys) }
    }

    /// The panel drew `hint`. True when this is the first time it was ever shown, which is when
    /// the preferences are to be written.
    @discardableResult
    public mutating func didDisplay(_ hint: Hint) -> Bool {
        guard pending.contains(hint) else { return false }
        return seen.insert(hint).inserted
    }

    /// The person closed `hint`. It is seen by then. True when this is the first time it was ever
    /// seen, as for `didDisplay`.
    @discardableResult
    public mutating func dismiss(_ hint: Hint) -> Bool {
        pending.remove(hint)
        return seen.insert(hint).inserted
    }

    /// The hints to draw, most important first: sharing before the keys.
    public var visible: [Hint] {
        Hint.allCases.filter(pending.contains)
    }
}
