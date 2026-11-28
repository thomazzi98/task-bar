import Foundation

/// What the person is told when files they attached to a meeting could not be added to it.
///
/// Attaching happens while the meeting starts, in the background, so a file that was moved, is
/// unreadable or does not fit on the disk would otherwise just be missing from the context the
/// assistant works from, with nobody the wiser.
public enum AttachmentNotice {
    /// How many names are spelled out before the rest are counted.
    static let namesShown = 3

    /// "Could not add Acme pricing.pdf.", "Could not add a.pdf and b.pdf." or "Could not add 5
    /// files: a.pdf, b.pdf, c.pdf and 2 more." Nil when nothing failed.
    public static func message(failed names: [String]) -> String? {
        let names = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return nil }
        if names.count == 1 { return "Could not add \(names[0])." }
        if names.count == 2 { return "Could not add \(names[0]) and \(names[1])." }

        let shown = names.prefix(namesShown).joined(separator: ", ")
        let rest = names.count - namesShown
        return "Could not add \(names.count) files: \(shown)" + (rest > 0 ? " and \(rest) more." : ".")
    }
}
