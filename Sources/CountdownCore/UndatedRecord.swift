import Foundation

public struct UndatedRecord: Identifiable, Codable, Equatable, Sendable {
    package static let maximumNoteLength = ContentLimits.standard.recordDescriptionCharacters

    public let id: UUID
    public var title: String
    public var note: String?
    public var subtasks: [Subtask]
    public var attachments: [EventAttachment]
    public var links: [EventLink]

    public init(
        id: UUID = UUID(),
        title: String,
        note: String? = nil,
        subtasks: [Subtask] = [],
        attachments: [EventAttachment] = [],
        links: [EventLink] = []
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.subtasks = subtasks
        self.attachments = attachments
        self.links = links
    }

    package static func isNoteAllowed(_ note: String, savedNote: String? = nil, limits: ContentLimits = .standard) -> Bool {
        note.count <= max(limits.recordDescriptionCharacters, savedNote?.count ?? 0)
    }

    package var editableContent: EditableItemContent {
        EditableItemContent(subtasks: subtasks, links: links, attachments: attachments)
    }

    package func normalized(limits: ContentLimits = .standard, preserving existing: Self? = nil) throws -> Self {
        guard Self.isNoteAllowed(note ?? "", savedNote: existing?.note, limits: limits) else {
            throw UndatedRecordError.note(limit: limits.recordDescriptionCharacters)
        }
        var result = self
        result.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if note != existing?.note {
            result.note = cleanedNote?.isEmpty == false ? cleanedNote : nil
        }
        let normalized = try editableContent.normalizedForSave(limits: limits, preserving: existing?.editableContent)
        result.subtasks = normalized.subtasks
        result.links = normalized.links
        guard !result.title.isEmpty else { throw UndatedRecordError.title }
        return result
    }

    func validateStoredValue() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw UndatedRecordError.title }
        guard Set(subtasks.map(\.id)).count == subtasks.count else { throw UndatedRecordError.identity }
        for subtask in subtasks { try subtask.validateStoredValue() }
        try EventLink.validateStoredLinks(links)
    }
}

package enum UndatedRecordError: LocalizedError {
    case title, note(limit: Int), unavailable, identity

    package var errorDescription: String? {
        switch self {
        case .title: AppText.string("record.error.titleRequired")
        case .note(let limit): AppText.string("record.error.noteTooLong", String(limit))
        case .unavailable: AppText.string("record.error.unavailable")
        case .identity: AppText.string("record.error.identity")
        }
    }
}
