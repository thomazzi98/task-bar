import Foundation

/// A file attached to a preset, kept inside the app's support folder so it outlives the original.
public struct PresetFile: Codable, Sendable, Equatable {
    public var name: String
    /// Relative to the support directory.
    public var storedPath: String

    public init(name: String, storedPath: String) {
        self.name = name
        self.storedPath = storedPath
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        storedPath = (try? container.decodeIfPresent(String.self, forKey: .storedPath)) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case name, storedPath }
}

/// Standing instructions for a kind of meeting ("Client call", "1:1 with my manager"), saved once
/// and applied to each meeting started with it.
public struct MeetingPreset: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    /// Who the user is, what the meeting is for and what they want from the assistant.
    public var instructions: String
    /// How answers should look in these meetings: bullets, more formal, longer. Optional. It is sent
    /// as its own element, and it wins over the assistant's default of one or two plain sentences.
    public var answerStyle: String
    /// Names, acronyms and product terms the recogniser and the assistant should know.
    public var glossary: String
    public var userName: String
    public var userRole: String
    /// Overrides the spoken language for meetings started with this preset.
    public var language: MeetingLanguage?
    public var otherPartyName: String?
    /// Whether the assistant may search the web during such a meeting. Off unless the user says so.
    public var allowsWebSearch: Bool
    /// Meetings with this preset start with the assistant answering the other side's questions by
    /// itself. Off unless the user says so: it uses the live model on every question.
    public var answersQuestionsAutomatically: Bool
    /// Meetings with this preset start with "Also record the screen" on: Start opens the picker first.
    /// Nothing is recorded without a choice in it, and nothing is sent anywhere.
    public var recordsScreen: Bool
    /// The model meetings with this preset start with. Nil uses the default from Settings.
    public var model: MeetingModelChoice?
    public var files: [PresetFile]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "",
        instructions: String = "",
        answerStyle: String = "",
        glossary: String = "",
        userName: String = "",
        userRole: String = "",
        language: MeetingLanguage? = nil,
        otherPartyName: String? = nil,
        allowsWebSearch: Bool = false,
        answersQuestionsAutomatically: Bool = false,
        recordsScreen: Bool = false,
        model: MeetingModelChoice? = nil,
        files: [PresetFile] = [],
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.instructions = instructions
        self.answerStyle = answerStyle
        self.glossary = glossary
        self.userName = userName
        self.userRole = userRole
        self.language = language
        self.otherPartyName = otherPartyName
        self.allowsWebSearch = allowsWebSearch
        self.answersQuestionsAutomatically = answersQuestionsAutomatically
        self.recordsScreen = recordsScreen
        self.model = model
        self.files = files
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, instructions, answerStyle, glossary, userName, userRole, language, otherPartyName
        case allowsWebSearch, answersQuestionsAutomatically, recordsScreen, model, files, createdAt, updatedAt
    }

    /// Lenient decoding, so a hand-edited file with missing or unknown values still loads.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? nil
        }
        id = value(.id) ?? UUID()
        name = value(.name) ?? ""
        instructions = value(.instructions) ?? ""
        answerStyle = value(.answerStyle) ?? ""
        glossary = value(.glossary) ?? ""
        userName = value(.userName) ?? ""
        userRole = value(.userRole) ?? ""
        let rawLanguage: String? = value(.language)
        language = rawLanguage.flatMap(MeetingLanguage.init(rawValue:))
        otherPartyName = value(.otherPartyName)
        allowsWebSearch = value(.allowsWebSearch) ?? false
        answersQuestionsAutomatically = value(.answersQuestionsAutomatically) ?? false
        recordsScreen = value(.recordsScreen) ?? false
        // Unreadable means "not set", not "Claude Code's default": a preset must not pick a model
        // the user never chose.
        let rawModel: String? = value(.model)
        model = rawModel.flatMap(MeetingModelChoice.parse)
        files = value(.files) ?? []
        createdAt = value(.createdAt) ?? Date()
        updatedAt = value(.updatedAt) ?? createdAt
    }

    /// The content of a meeting's `context/preset.md`: the instructions, the answer style and the
    /// glossary, each under its own heading, leaving out whichever is empty. Empty when the preset
    /// has none of them.
    public func contextMarkdown() -> String {
        var sections: [String] = []
        for (heading, body) in [("Instructions", instructions), ("Answer style", answerStyle), ("Glossary", glossary)] {
            let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { sections.append("# \(heading)\n\n\(text)") }
        }
        return sections.isEmpty ? "" : sections.joined(separator: "\n\n") + "\n"
    }
}

/// On-disk envelope for the presets list (`meeting-presets.json`).
public struct MeetingPresetsDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var presets: [MeetingPreset]

    public init(schemaVersion: Int = MeetingPresetsDocument.currentSchemaVersion, presets: [MeetingPreset] = []) {
        self.schemaVersion = schemaVersion
        self.presets = presets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? container.decodeIfPresent(Int.self, forKey: .schemaVersion))
            ?? MeetingPresetsDocument.currentSchemaVersion
        // Not swallowed: a file whose list is unreadable should be quarantined by the store, not
        // loaded as "no presets" and then overwritten.
        presets = try container.decodeIfPresent([MeetingPreset].self, forKey: .presets) ?? []
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, presets }
}
