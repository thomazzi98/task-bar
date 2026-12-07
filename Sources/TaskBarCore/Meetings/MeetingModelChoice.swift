import Foundation

/// One entry of the model picker: the exact string `--model` receives, and how to call it.
public struct MeetingModelOption: Sendable, Equatable, Identifiable {
    /// A model alias or a full model name, passed to the CLI as it is.
    public let id: String
    /// What a menu says: "Claude Sonnet 5.5".
    public let title: String
    /// For tight spaces and the answer card: "Sonnet 5.5".
    public let shortLabel: String

    public init(id: String, title: String, shortLabel: String) {
        self.id = id
        self.title = title
        self.shortLabel = shortLabel
    }
}

/// A heading of the picker and the models under it, newest first.
public struct MeetingModelGroup: Sendable, Equatable, Identifiable {
    public let title: String
    public let options: [MeetingModelOption]

    public var id: String { title }

    public init(title: String, options: [MeetingModelOption]) {
        self.title = title
        self.options = options
    }
}

/// The models the pickers list by name.
///
/// This is a snapshot, kept in one place: the CLI has no command that lists the models an account
/// can use, so nothing here is discovered. "Other…" in every picker covers anything newer, and
/// "Claude Code default" leaves the choice to the user's own Claude Code. The identifiers carry no
/// date suffix on purpose; they are what the CLI accepts.
public enum MeetingModelCatalogue {
    /// The three aliases. The CLI maps each to whatever it considers current, so they keep working
    /// as models change, and they are what the app stored before it listed models by name.
    public static let latest = MeetingModelGroup(title: "Latest", options: [
        MeetingModelOption(id: "opus", title: "Opus (latest)", shortLabel: "Opus"),
        MeetingModelOption(id: "sonnet", title: "Sonnet (latest)", shortLabel: "Sonnet"),
        MeetingModelOption(id: "haiku", title: "Haiku (latest)", shortLabel: "Haiku")
    ])

    public static let fable = MeetingModelGroup(title: "Fable", options: [
        MeetingModelOption(id: "claude-fable-5-2", title: "Claude Fable 5.2", shortLabel: "Fable 5.2"),
        MeetingModelOption(id: "claude-fable-5-1", title: "Claude Fable 5.1", shortLabel: "Fable 5.1"),
        MeetingModelOption(id: "claude-fable-5", title: "Claude Fable 5", shortLabel: "Fable 5")
    ])

    public static let opus = MeetingModelGroup(title: "Opus", options: [
        MeetingModelOption(id: "claude-opus-5-5", title: "Claude Opus 5.5", shortLabel: "Opus 5.5"),
        MeetingModelOption(id: "claude-opus-5", title: "Claude Opus 5", shortLabel: "Opus 5"),
        MeetingModelOption(id: "claude-opus-4-8", title: "Claude Opus 4.8", shortLabel: "Opus 4.8"),
        MeetingModelOption(id: "claude-opus-4-7", title: "Claude Opus 4.7", shortLabel: "Opus 4.7"),
        MeetingModelOption(id: "claude-opus-4-6", title: "Claude Opus 4.6", shortLabel: "Opus 4.6")
    ])

    public static let sonnet = MeetingModelGroup(title: "Sonnet", options: [
        MeetingModelOption(id: "claude-sonnet-5-5", title: "Claude Sonnet 5.5", shortLabel: "Sonnet 5.5"),
        MeetingModelOption(id: "claude-sonnet-5", title: "Claude Sonnet 5", shortLabel: "Sonnet 5"),
        MeetingModelOption(id: "claude-sonnet-4-6", title: "Claude Sonnet 4.6", shortLabel: "Sonnet 4.6")
    ])

    public static let haiku = MeetingModelGroup(title: "Haiku", options: [
        MeetingModelOption(id: "claude-haiku-5-5", title: "Claude Haiku 5.5", shortLabel: "Haiku 5.5")
    ])

    /// The model families, newest generation first inside each. The picker lists them as
    /// submenus, after the three "latest" aliases.
    public static let families = [fable, opus, sonnet, haiku]

    public static let groups = [latest] + families

    public static let all = groups.flatMap(\.options)

    public static func option(withID id: String) -> MeetingModelOption? {
        all.first { $0.id == id }
    }
}

/// Which Claude model answers for a meeting: one of the catalogue's, a name the user typed, or
/// whatever the user's own Claude Code is set to.
///
/// It is stored as one string, in settings and in `meeting.json`. `default` stands for Claude
/// Code's own choice (no `--model` argument at all); anything else is the model name. The aliases
/// `haiku`, `sonnet` and `opus`, which earlier versions stored, are ordinary names here.
public struct MeetingModelChoice: Hashable, Sendable, Codable {
    /// Longer than any model identifier the CLI documents, and enough for a Bedrock ARN.
    public static let maximumNameLength = 128

    /// What `storedValue` is for Claude Code's default.
    public static let defaultStoredValue = "default"

    /// The model name, or nil for Claude Code's default.
    private let name: String?

    private init(name: String?) {
        self.name = name
    }

    /// No `--model` argument: Claude Code uses what the user configured there.
    public static let claudeCodeDefault = MeetingModelChoice(name: nil)

    /// What live answers start with until the user picks another: the fastest model, because an
    /// answer is read in a glance while someone is talking. On a warm process with `--effort low`,
    /// a plain answer took a median 0.62 s to its first word and 0.9 s in all, against 0.84 s and
    /// 1.7 s on Sonnet 5.5 (eight runs each, one Mac, CLI 2.1.332).
    public static let liveDefault = MeetingModelChoice(name: "claude-haiku-5-5")

    /// What the summary and the questions asked after the meeting start with. Nobody waits on them
    /// in the middle of a conversation, so the model that writes the better text is used.
    public static let summaryDefault = MeetingModelChoice(name: "claude-sonnet-5-5")

    /// A catalogue entry.
    public init(_ option: MeetingModelOption) {
        self.init(name: option.id)
    }

    /// Reads a stored or typed value. Nil when the text is not a usable model name, so a caller
    /// can say so instead of quietly choosing something else.
    public static func parse(_ text: String) -> MeetingModelChoice? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased() == defaultStoredValue { return claudeCodeDefault }
        guard isValidName(trimmed) else { return nil }
        return MeetingModelChoice(name: trimmed)
    }

    /// A stored value, with the default choice standing in for one that cannot be read, such as an
    /// empty string or a name edited by hand into something the CLI could not take.
    public init(storedValue: String) {
        self = Self.parse(storedValue) ?? .claudeCodeDefault
    }

    /// A model name is letters, digits and `. - _ : [ ] / @`, up to `maximumNameLength`, and does
    /// not start with a dash (the CLI would read it as another option). The text must already be trimmed.
    public static func isValidName(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= maximumNameLength, text.first != "-" else { return false }
        return text.unicodeScalars.allSatisfy(allowedCharacters.contains)
    }

    private static let allowedCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:[]/@"
    )

    // MARK: Using it

    /// The value for the CLI's `--model`, or nil to leave the flag out.
    public var modelArgument: String? { name }

    /// The one string that is saved.
    public var storedValue: String { name ?? Self.defaultStoredValue }

    public var isClaudeCodeDefault: Bool { name == nil }

    /// The catalogue entry this is, if it is one.
    public var option: MeetingModelOption? { name.flatMap(MeetingModelCatalogue.option(withID:)) }

    /// A name the user typed: neither the default nor in the catalogue.
    public var isCustom: Bool { name != nil && option == nil }

    /// What a menu or a setting says.
    public var title: String {
        guard let name else { return "Claude Code default" }
        return option?.title ?? name
    }

    /// For the panel, a chip and an answer card.
    public var shortLabel: String {
        guard let name else { return "Default" }
        return option?.shortLabel ?? Self.label(forModelName: name)
    }

    /// A short, readable name for any model identifier, such as the one the CLI reports:
    /// `claude-haiku-4-5-20251001` becomes "Haiku 4.5". Anything else loses a leading `claude-`
    /// and is cut at 22 characters.
    public static func label(forModelName name: String) -> String {
        let bracket = name.firstIndex(of: "[") ?? name.endIndex
        let tail = String(name[bracket...])
        let parts = name[..<bracket].split(separator: "-").map(String.init)
        if parts.count >= 3, parts[0] == "claude",
           ["fable", "opus", "sonnet", "haiku"].contains(parts[1]),
           isVersionNumber(parts[2]) {
            var version = parts[2]
            var rest = parts.dropFirst(3)
            if let minor = rest.first, isVersionNumber(minor) {
                version += "." + minor
                rest = rest.dropFirst()
            }
            if rest.isEmpty || (rest.count == 1 && rest[rest.startIndex].count == 8 && rest[rest.startIndex].allSatisfy(isDigit)) {
                return parts[1].capitalized + " " + version + (tail.isEmpty ? "" : " " + tail)
            }
        }
        let bare = name.hasPrefix("claude-") ? String(name.dropFirst("claude-".count)) : name
        return bare.count > 22 ? String(bare.prefix(21)) + "…" : bare
    }

    private static func isVersionNumber(_ text: String) -> Bool {
        (1...2).contains(text.count) && text.allSatisfy(isDigit)
    }

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    // MARK: Codable

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(storedValue: (try? container.decode(String.self)) ?? "")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storedValue)
    }
}

/// The two default models in Settings, and how the single one earlier versions stored becomes them.
public enum MeetingModelDefaults {
    /// The pair to use, given what is stored. A `legacy` value (the one "Default model" of earlier
    /// versions) belongs to the summary row: it was what the summary and the questions after the
    /// meeting used, and the person chose it for them. Live answers get the fast default, because
    /// they were not a separate choice then. A value that is stored for either row wins over it.
    public static func resolve(
        legacy: String?,
        live: String?,
        summary: String?
    ) -> (live: MeetingModelChoice, summary: MeetingModelChoice) {
        (
            live: live.map(MeetingModelChoice.init(storedValue:)) ?? .liveDefault,
            summary: summary.map(MeetingModelChoice.init(storedValue:))
                ?? legacy.map(MeetingModelChoice.init(storedValue:))
                ?? .summaryDefault
        )
    }
}

extension MeetingAgentInfo {
    /// The model that answers during the meeting, or `fallback` for a document that never recorded one.
    public func chosenModel(default fallback: MeetingModelChoice) -> MeetingModelChoice {
        model.map(MeetingModelChoice.init(storedValue:)) ?? fallback
    }

    /// The model for the summary and for questions after the meeting. A document from before the
    /// two were separate has only `model`, which is what wrote its summary, so that is kept; a
    /// document with neither gets `fallback`.
    public func chosenSummaryModel(default fallback: MeetingModelChoice) -> MeetingModelChoice {
        (summaryModel ?? model).map(MeetingModelChoice.init(storedValue:)) ?? fallback
    }
}
