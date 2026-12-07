import Foundation

/// The names a screen recording's files get.
///
/// A recording is written to a partial file beside where it will end up, and becomes the final file
/// only when it is finished. The partial one is a fragmented QuickTime movie, which a player can
/// open as far as it got when the app or the Mac died; its name says what it is so the app can find
/// and finish it the next time it starts.
public enum ScreenRecordingFileNames {
    public static let finalExtension = "mp4"
    /// What follows the final file's base name on a recording that is not finished.
    public static let partialSuffix = ".recording.mov"
    /// Long enough to read, short enough for any file system and any chat app.
    public static let maximumNameLength = 60
    /// The same name in UTF-8 bytes, which is what a file system counts: 255 for a whole name, and
    /// this one sits between a date of 16 bytes and a suffix of 14, with room for a number.
    public static let maximumNameBytes = 120
    public static let fallbackName = "Recording"

    /// `2026-11-28 1430 Safari`: when it started, then what it shows. The time is to the minute,
    /// which is how a person finds yesterday's recording; two in one minute get a number.
    public static func baseName(startedAt: Date, name: String, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "\(formatter.string(from: startedAt)) \(safeComponent(name))"
    }

    /// `text` made safe to put in a file name on any system the file may be sent to: no
    /// separators or characters Windows refuses, no control characters, no characters that change
    /// how the name reads (the direction overrides that make "gpm.exe" display as "exe.mpg"), no
    /// leading dot (which would hide the file), no trailing dots or spaces, and no more than
    /// `maximumNameLength` characters or `maximumNameBytes` bytes.
    public static func safeComponent(_ text: String) -> String {
        // Foundation's control characters include the format ones, which would turn every joiner and
        // direction mark into a space and split the word they are in: they are told apart here.
        let refused = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines)
        let cleaned = text.unicodeScalars.compactMap { scalar -> Character? in
            if refused.contains(scalar) || scalar.properties.generalCategory == .control { return " " }
            return isInvisibleFormat(scalar) ? nil : Character(scalar)
        }
        let collapsed = String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let trimmed = truncated(collapsed).trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        return trimmed.isEmpty ? fallbackName : trimmed
    }

    /// Format characters draw nothing and can reorder what is around them. The joiners stay: scripts
    /// such as Persian need them to spell a word, and they cannot reorder anything.
    private static func isInvisibleFormat(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .format && scalar != "\u{200C}" && scalar != "\u{200D}"
    }

    /// Cut at a character, never inside one, within both limits.
    private static func truncated(_ text: String) -> String {
        var result = ""
        var bytes = 0
        for character in text.prefix(maximumNameLength) {
            let size = character.utf8.count
            guard bytes + size <= maximumNameBytes else { break }
            bytes += size
            result.append(character)
        }
        return result
    }

    /// The file name for a recording whose base name is `base`: `<base>.mp4`, or `<base> 2.mp4`,
    /// `<base> 3.mp4` when that is taken. A name is taken when the final file, its partial one or
    /// its conversion leftover exists: a recording that is still being written holds the second,
    /// and the third may be what a crash left (which the next launch deals with, not this).
    public static func finalName(base: String, isTaken: (String) -> Bool) -> String {
        var number = 1
        while true {
            let candidate = number == 1 ? base : "\(base) \(number)"
            let name = "\(candidate).\(finalExtension)"
            if !isTaken(name), !isTaken(partialName(forFinal: name)), !isTaken(scratchName(forFinal: name)) { return name }
            number += 1
        }
    }

    /// `2026-11-28 1430 Safari.mp4` is written as `2026-11-28 1430 Safari.recording.mov`.
    public static func partialName(forFinal name: String) -> String {
        let url = URL(fileURLWithPath: name)
        let base = url.pathExtension == finalExtension ? url.deletingPathExtension().lastPathComponent : name
        return base + partialSuffix
    }

    public static func isPartial(_ name: String) -> Bool {
        name.hasSuffix(partialSuffix) && name.count > partialSuffix.count
    }

    /// What the MP4 is called while it is being made from the partial movie. A crash during that
    /// leaves a file that is not a recording, and the partial one is still there to start over from.
    public static let scratchSuffix = ".recording.mp4"

    public static func scratchName(forFinal name: String) -> String {
        let url = URL(fileURLWithPath: name)
        let base = url.pathExtension == finalExtension ? url.deletingPathExtension().lastPathComponent : name
        return base + scratchSuffix
    }

    /// The partial movie a conversion leftover was being made from. A `.recording.mp4` is ours only
    /// when this file is beside it: the name alone is not enough to take a file for ours and
    /// delete it.
    public static func partialName(forScratch name: String) -> String? {
        guard isScratch(name) else { return nil }
        return String(name.dropLast(scratchSuffix.count)) + partialSuffix
    }

    public static func isScratch(_ name: String) -> Bool {
        name.hasSuffix(scratchSuffix) && name.count > scratchSuffix.count
    }

    /// The leftovers of an interrupted conversion among the names in a folder.
    public static func scratchFiles(in names: [String]) -> [String] {
        names.filter(isScratch).sorted()
    }

    /// The final name a partial file was heading for, or nil for a name that is not a partial one.
    public static func finalName(forPartial name: String) -> String? {
        guard isPartial(name) else { return nil }
        return String(name.dropLast(partialSuffix.count)) + ".\(finalExtension)"
    }

    /// The partial files among the names in a folder, in a stable order.
    public static func partials(in names: [String]) -> [String] {
        names.filter(isPartial).sorted()
    }
}
