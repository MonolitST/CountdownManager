import Foundation

public struct ContentLimits: Decodable, Equatable, Sendable {
    public static let standard = ContentLimits()

    public let subtaskTextCharacters: Int
    public let eventNoteCharacters: Int
    public let recordDescriptionCharacters: Int
    public let moneyOperationNoteCharacters: Int
    public let subtasksPerItem: Int
    public let attachmentsPerItem: Int
    public let linksPerItem: Int

    package init(subtaskTextCharacters: Int = 150, eventNoteCharacters: Int = 300,
                 recordDescriptionCharacters: Int = 500, moneyOperationNoteCharacters: Int = 80,
                 subtasksPerItem: Int = 20, attachmentsPerItem: Int = 20, linksPerItem: Int = 20) {
        self.subtaskTextCharacters = subtaskTextCharacters
        self.eventNoteCharacters = eventNoteCharacters
        self.recordDescriptionCharacters = recordDescriptionCharacters
        self.moneyOperationNoteCharacters = moneyOperationNoteCharacters
        self.subtasksPerItem = subtasksPerItem
        self.attachmentsPerItem = attachmentsPerItem
        self.linksPerItem = linksPerItem
    }

    private enum CodingKeys: String, CodingKey {
        case subtaskTextCharacters = "subtask_text_characters"
        case eventNoteCharacters = "event_note_characters"
        case recordDescriptionCharacters = "record_description_characters"
        case moneyOperationNoteCharacters = "money_operation_note_characters"
        case subtasksPerItem = "subtasks_per_item"
        case attachmentsPerItem = "attachments_per_item"
        case linksPerItem = "links_per_item"
    }

    public init(from decoder: Decoder) throws {
        try self.init(from: decoder, defaults: .standard)
    }

    package init(from decoder: Decoder, defaults: ContentLimits) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func limit(_ key: CodingKeys, fallback: Int, minimum: Int = 0) throws -> Int {
            guard values.contains(key) else { return fallback }
            let result = try values.decode(Int.self, forKey: key)
            guard result >= minimum else {
                throw DecodingError.dataCorruptedError(forKey: key, in: values,
                                                       debugDescription: "Expected an integer of at least \(minimum).")
            }
            return result
        }
        subtaskTextCharacters = try limit(.subtaskTextCharacters, fallback: defaults.subtaskTextCharacters, minimum: 1)
        eventNoteCharacters = try limit(.eventNoteCharacters, fallback: defaults.eventNoteCharacters)
        recordDescriptionCharacters = try limit(.recordDescriptionCharacters, fallback: defaults.recordDescriptionCharacters)
        moneyOperationNoteCharacters = try limit(.moneyOperationNoteCharacters, fallback: defaults.moneyOperationNoteCharacters)
        subtasksPerItem = try limit(.subtasksPerItem, fallback: defaults.subtasksPerItem)
        attachmentsPerItem = try limit(.attachmentsPerItem, fallback: defaults.attachmentsPerItem)
        linksPerItem = try limit(.linksPerItem, fallback: defaults.linksPerItem)
    }
}

/// A civil date, independent of the time zone in which it was created.
public struct Day: Codable, Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(_ date: Date, calendar: Calendar = Self.calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        year = parts.year!; month = parts.month!; day = parts.day!
    }

    private enum CodingKeys: String, CodingKey { case year, month, day }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let year = try values.decode(Int.self, forKey: .year)
        let month = try values.decode(Int.self, forKey: .month)
        let day = try values.decode(Int.self, forKey: .day)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day)
        guard (1...9999).contains(year),
              let date = calendar.date(from: components) else {
            throw DecodingError.dataCorruptedError(
                forKey: .day,
                in: values,
                debugDescription: "Invalid Gregorian date"
            )
        }
        let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else {
            throw DecodingError.dataCorruptedError(
                forKey: .day,
                in: values,
                debugDescription: "Invalid Gregorian date"
            )
        }

        self.year = year
        self.month = month
        self.day = day
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(year, forKey: .year)
        try values.encode(month, forKey: .month)
        try values.encode(day, forKey: .day)
    }

    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    public func date(calendar: Calendar = Self.calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    public func days(from today: Day, calendar: Calendar = Self.calendar) -> Int {
        calendar.dateComponents([.day], from: today.date(calendar: calendar), to: date(calendar: calendar)).day ?? 0
    }

    public static func < (lhs: Day, rhs: Day) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

public struct Subtask: Identifiable, Codable, Equatable, Sendable {
    public static let maximumCount = ContentLimits.standard.subtasksPerItem
    public static let maximumTextLength = ContentLimits.standard.subtaskTextCharacters

    public let id: UUID
    public var text: String
    public var isCompleted: Bool

    public init(id: UUID = UUID(), text: String, isCompleted: Bool = false, limits: ContentLimits = .standard) throws {
        self.id = id
        self.text = text
        self.isCompleted = isCompleted
        try normalizeAndValidate(maximumLength: limits.subtaskTextCharacters)
    }

    package init(draftID: UUID) {
        id = draftID
        text = ""
        isCompleted = false
    }

    public init(copying subtask: Subtask) {
        id = UUID()
        text = subtask.text
        isCompleted = false
    }

    private enum CodingKeys: String, CodingKey { case id, text, isCompleted }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        text = try values.decode(String.self, forKey: .text)
        isCompleted = try values.decode(Bool.self, forKey: .isCompleted)
        try validateStoredValue()
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(text, forKey: .text)
        try values.encode(isCompleted, forKey: .isCompleted)
    }

    mutating func normalizeAndValidate(maximumLength: Int) throws {
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try validateStoredValue()
        guard text.count <= maximumLength else { throw CountdownError.subtaskLength(limit: maximumLength) }
    }

    func validateStoredValue() throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CountdownError.subtaskText
        }
    }
}

public struct Countdown: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var note: String?
    public var date: Day
    public var emoji: String
    public var subtasks: [Subtask]
    public var showsWeather: Bool
    public var keepsAfterDate: Bool
    public var usesAutomaticTitle: Bool
    public var isDay: Bool
    public var links: [EventLink]
    public var attachments: [EventAttachment]

    public init(
        id: UUID = UUID(),
        title: String,
        note: String? = nil,
        date: Day,
        emoji: String,
        subtasks: [Subtask] = [],
        showsWeather: Bool = false,
        keepsAfterDate: Bool = false,
        usesAutomaticTitle: Bool = false,
        isDay: Bool = false,
        attachments: [EventAttachment] = [],
        links: [EventLink] = []
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.date = date
        self.emoji = emoji
        self.subtasks = subtasks
        self.showsWeather = showsWeather
        self.keepsAfterDate = keepsAfterDate
        self.usesAutomaticTitle = usesAutomaticTitle
        self.isDay = isDay
        self.attachments = attachments
        self.links = links
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, note, date, emoji, subtasks, showsWeather, keepsAfterDate, usesAutomaticTitle, isDay, attachments, links
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        note = try values.decodeIfPresent(String.self, forKey: .note)
        date = try values.decode(Day.self, forKey: .date)
        emoji = try values.decode(String.self, forKey: .emoji)
        subtasks = try values.decodeIfPresent([Subtask].self, forKey: .subtasks) ?? []
        showsWeather = values.contains(.showsWeather) ? try values.decode(Bool.self, forKey: .showsWeather) : false
        keepsAfterDate = values.contains(.keepsAfterDate) ? try values.decode(Bool.self, forKey: .keepsAfterDate) : false
        usesAutomaticTitle = values.contains(.usesAutomaticTitle)
            ? try values.decode(Bool.self, forKey: .usesAutomaticTitle) : false
        isDay = values.contains(.isDay) ? try values.decode(Bool.self, forKey: .isDay) : usesAutomaticTitle
        attachments = values.contains(.attachments)
            ? try values.decode([EventAttachment].self, forKey: .attachments) : []
        guard Set(attachments.map(\.id)).count == attachments.count else {
            throw EventAttachmentError.invalidMetadata
        }
        links = values.contains(.links) ? try values.decode([EventLink].self, forKey: .links) : []
        try EventLink.validateStoredLinks(links)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(title, forKey: .title)
        try values.encodeIfPresent(note, forKey: .note)
        try values.encode(date, forKey: .date)
        try values.encode(emoji, forKey: .emoji)
        try values.encode(subtasks, forKey: .subtasks)
        if showsWeather { try values.encode(true, forKey: .showsWeather) }
        if keepsAfterDate { try values.encode(true, forKey: .keepsAfterDate) }
        if usesAutomaticTitle { try values.encode(true, forKey: .usesAutomaticTitle) }
        try values.encode(isDay, forKey: .isDay)
        if !attachments.isEmpty { try values.encode(attachments, forKey: .attachments) }
        if !links.isEmpty { try values.encode(links, forKey: .links) }
    }

    public func isAvailable(on today: Day) -> Bool {
        keepsAfterDate || date >= today
    }

    package var displayTitle: String {
        usesAutomaticTitle ? automaticEventTitle(for: date) : title
    }
}

extension Array where Element == Subtask {
    package mutating func toggleCompletion(id: UUID) throws {
        guard let index = firstIndex(where: { $0.id == id }) else { throw CountdownError.subtaskNotFound }
        self[index].isCompleted.toggle()
    }

    package mutating func applyReorder(_ move: SubtaskReorder, to index: Int) throws -> Bool {
        guard self == move.original else { throw CountdownError.subtaskOrderChanged }
        guard index != move.originalIndex, let reordered = move.reordered(to: index) else { return false }
        self = reordered
        return true
    }
}

package struct SubtaskReorder {
    package let original: [Subtask]
    package let subtaskID: UUID
    package let group: [Subtask]
    package let originalIndex: Int
    private let groupIndices: [Int]

    package init?(subtasks: [Subtask], subtaskID: UUID) {
        guard Set(subtasks.map(\.id)).count == subtasks.count,
              let task = subtasks.first(where: { $0.id == subtaskID }) else { return nil }
        let indices = subtasks.indices.filter { subtasks[$0].isCompleted == task.isCompleted }
        let group = indices.map { subtasks[$0] }
        guard let index = group.firstIndex(where: { $0.id == subtaskID }) else { return nil }
        original = subtasks
        self.subtaskID = subtaskID
        self.group = group
        originalIndex = index
        groupIndices = indices
    }

    package func reordered(to destination: Int) -> [Subtask]? {
        guard group.indices.contains(destination) else { return nil }
        var ordered = group
        let task = ordered.remove(at: originalIndex)
        ordered.insert(task, at: destination)
        var result = original
        for (index, value) in zip(groupIndices, ordered) {
            result[index] = value
        }
        return result
    }
}

public enum CountdownError: LocalizedError {
    case title, date, emoji, eventNotFound, subtaskNotFound
    case note(limit: Int)
    case subtaskText, subtaskLength(limit: Int), subtaskCount(limit: Int), subtaskOrderChanged
    case copyIdentity

    public var errorDescription: String? {
        switch self {
        case .title: return AppText.string("event.error.titleRequired")
        case .note(let limit): return AppText.string("event.error.noteTooLong", String(limit))
        case .date: return AppText.string("event.error.invalidDate")
        case .emoji: return AppText.string("event.error.invalidIcon")
        case .eventNotFound: return AppText.string("event.error.missingEvent")
        case .subtaskNotFound: return AppText.string("event.error.missingSubtask")
        case .subtaskText: return AppText.string("event.error.subtaskTextRequired")
        case .subtaskLength(let limit): return AppText.string("event.error.subtaskTooLong", String(limit))
        case .subtaskCount(let limit): return AppText.string("event.error.subtaskLimit", String(limit))
        case .subtaskOrderChanged: return AppText.string("event.error.subtaskOrderChanged")
        case .copyIdentity: return AppText.string("event.error.copyIdentity")
        }
    }
}

public enum CountdownNote {
    public static let maximumLength = ContentLimits.standard.eventNoteCharacters

    public static func allowedLength(savedNote: String?, limits: ContentLimits = .standard) -> Int {
        max(limits.eventNoteCharacters, savedNote?.count ?? 0)
    }

    public static func isAllowed(_ note: String, savedNote: String? = nil, limits: ContentLimits = .standard) -> Bool {
        note.count <= allowedLength(savedNote: savedNote, limits: limits)
    }
}

private func validateSubtaskIdentities(_ subtasks: [Subtask]) throws {
    guard Set(subtasks.map(\.id)).count == subtasks.count else { throw CountdownError.subtaskOrderChanged }
}

/// Builds the copy's initial rows and keeps their source identities through subsequent edits.
/// This information belongs to the draft and is never persisted with a saved event.
package struct EventCopyInheritance: Equatable {
    let sourceID: UUID
    package let subtasks: [Subtask]
    package let links: [EventLink]
    private let subtaskOrigins: [UUID: UUID]
    private let linkOrigins: [UUID: UUID]

    package init(source: Countdown) {
        sourceID = source.id
        subtasks = source.subtasks.map(Subtask.init(copying:))
        links = source.links.map { EventLink(name: $0.name, address: $0.address) }
        subtaskOrigins = Dictionary(uniqueKeysWithValues: zip(subtasks.map(\.id), source.subtasks.map(\.id)))
        linkOrigins = Dictionary(uniqueKeysWithValues: zip(links.map(\.id), source.links.map(\.id)))
    }

    package func originalSubtaskID(for copiedID: UUID) -> UUID? { subtaskOrigins[copiedID] }
    func originalLinkID(for copiedID: UUID) -> UUID? { linkOrigins[copiedID] }
}

/// Material quotas apply to mutations. Persisted snapshots are validated separately
/// so a change to a preference never makes already saved content unreadable.
package struct EditableItemContent {
    package var subtasks: [Subtask]
    package var links: [EventLink]
    package var attachments: [EventAttachment]

    package init(subtasks: [Subtask], links: [EventLink], attachments: [EventAttachment]) {
        self.subtasks = subtasks
        self.links = links
        self.attachments = attachments
    }

    package func normalizedForSave(limits: ContentLimits, preserving original: Self? = nil,
                                   inheritance: EventCopyInheritance? = nil) throws -> Self {
        var result = self
        try result.normalizeSubtasks(limits: limits, preserving: original?.subtasks ?? [], inheritance: inheritance)
        result.links = links.map { $0.normalized() }
        try EventLink.validateStoredLinks(result.links)
        try result.validateLinkQuota(limits: limits, preserving: original?.links ?? [], inheritance: inheritance)
        guard Set(attachments.map(\.id)).count == attachments.count else {
            throw EventAttachmentError.invalidMetadata
        }
        if attachments.count > limits.attachmentsPerItem {
            let oldAttachments = (original?.attachments ?? []).reduce(into: [UUID: EventAttachment]()) { $0[$1.id] = $1 }
            guard attachments.allSatisfy({ oldAttachments[$0.id] == $0 }) else {
                throw EventAttachmentError.limitExceeded(maximum: limits.attachmentsPerItem)
            }
        }
        return result
    }

    private mutating func normalizeSubtasks(limits: ContentLimits, preserving originals: [Subtask],
                                            inheritance: EventCopyInheritance?) throws {
        try validateSubtaskIdentities(subtasks)
        let oldLengths = originals.reduce(into: [UUID: Int]()) { $0[$1.id] = $1.text.count }
        var retainedIDs: Set<UUID> = []
        for index in subtasks.indices {
            let id = subtasks[index].id
            let originalID = inheritance == nil ? id : inheritance?.originalSubtaskID(for: id)
            let savedLength = originalID.flatMap { oldLengths[$0] }
            if let originalID, !retainedIDs.insert(originalID).inserted { throw CountdownError.copyIdentity }
            if subtasks.count > limits.subtasksPerItem, savedLength == nil {
                throw CountdownError.subtaskCount(limit: limits.subtasksPerItem)
            }
            let allowance = max(limits.subtaskTextCharacters, savedLength ?? 0)
            try subtasks[index].normalizeAndValidate(maximumLength: allowance)
        }
    }

    private func validateLinkQuota(limits: ContentLimits, preserving originals: [EventLink],
                                   inheritance: EventCopyInheritance?) throws {
        let originalLinks = originals.reduce(into: [UUID: EventLink]()) { $0[$1.id] = $1 }
        var retainedIDs: Set<UUID> = []
        for link in links {
            let originalID = inheritance == nil ? link.id : inheritance?.originalLinkID(for: link.id)
            let original = originalID.flatMap { originalLinks[$0] }
            if let originalID, !retainedIDs.insert(originalID).inserted { throw CountdownError.copyIdentity }
            if links.count > limits.linksPerItem {
                guard let original, inheritance == nil || link.address == original.normalized().address else {
                    throw EventLinkError.limit(maximum: limits.linksPerItem)
                }
            }
        }
    }
}

extension Countdown {
    package var editableContent: EditableItemContent {
        EditableItemContent(subtasks: subtasks, links: links, attachments: attachments)
    }
}

public struct CountdownData: Codable, Equatable, Sendable {
    public var items: [Countdown] = []
    public var primaryID: UUID?
    public init() {}

    func validateContentForPersistence() throws {
        for item in items {
            try EventLink.validateStoredLinks(item.links)
            // Older event snapshots accepted repeated task identities. A new edit validates the
            // edited rows, but opening or saving a different event must preserve the old snapshot.
            for subtask in item.subtasks { try subtask.validateStoredValue() }
        }
    }

    public mutating func normalize(today: Day) {
        items.removeAll { !$0.isAvailable(on: today) }
        if !items.contains(where: { $0.id == primaryID }) {
            primaryID = nil
        }
    }

    public mutating func save(_ item: Countdown, primary: Bool, today: Day, limits: ContentLimits = .standard) throws {
        try save(item, primary: primary, today: today, inheritedSource: nil, inheritance: nil, limits: limits)
    }

    /// Validates a new copy before the repository replaces inherited file references with owned copies.
    public mutating func saveCopy(_ item: Countdown, sourceID: UUID, primary: Bool, today: Day,
                                  limits: ContentLimits = .standard) throws {
        try saveCopy(item, sourceID: sourceID, primary: primary, today: today, limits: limits, inheritance: nil)
    }

    package mutating func saveCopy(
        _ item: Countdown, sourceID: UUID, primary: Bool, today: Day,
        limits: ContentLimits, inheritance: EventCopyInheritance?
    ) throws {
        guard let source = items.first(where: { $0.id == sourceID && $0.isAvailable(on: today) }) else {
            throw CountdownError.eventNotFound
        }
        if let inheritance, inheritance.sourceID != sourceID { throw CountdownError.copyIdentity }
        guard !items.contains(where: { $0.id == item.id }) else { throw CountdownError.copyIdentity }
        let savedTaskIDs = Set(items.flatMap { $0.subtasks.map(\.id) })
        let savedLinkIDs = Set(items.flatMap { $0.links.map(\.id) })
        guard item.subtasks.allSatisfy({ !$0.isCompleted && !savedTaskIDs.contains($0.id) }),
              item.links.allSatisfy({ !savedLinkIDs.contains($0.id) }) else {
            throw CountdownError.copyIdentity
        }
        try save(item, primary: primary, today: today, inheritedSource: source, inheritance: inheritance, limits: limits)
    }

    private mutating func save(_ item: Countdown, primary: Bool, today: Day, inheritedSource: Countdown?,
                               inheritance: EventCopyInheritance?, limits: ContentLimits) throws {
        var cleaned = item
        // Keep the persisted title compatible with older versions. The UI derives its localized title from the date.
        cleaned.title = item.usesAutomaticTitle
            ? storedAutomaticEventTitle(for: item.date) : item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.note = item.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.note?.isEmpty == true { cleaned.note = nil }
        cleaned.emoji = item.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.title.isEmpty else { throw CountdownError.title }
        let savedItem = items.first { $0.id == item.id && $0.isAvailable(on: today) }
        let previous = inheritedSource ?? savedItem
        let savedNote = previous?.note
        guard CountdownNote.isAllowed(item.note ?? "", savedNote: savedNote, limits: limits) else {
            throw CountdownError.note(limit: limits.eventNoteCharacters)
        }
        if item.note == savedNote { cleaned.note = savedNote }
        let retainedPastDate = cleaned.keepsAfterDate && savedItem?.keepsAfterDate == true
            && cleaned.date == savedItem?.date
        guard cleaned.date >= today || retainedPastDate else { throw CountdownError.date }
        guard cleaned.emoji.isEmpty || Self.isEmoji(cleaned.emoji) else { throw CountdownError.emoji }
        let content = item.editableContent
        let normalized = try content.normalizedForSave(limits: limits, preserving: previous?.editableContent,
                                                       inheritance: inheritance)
        cleaned.links = normalized.links
        cleaned.subtasks = normalized.subtasks
        normalize(today: today)
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = cleaned }
        else { items.append(cleaned) }
        if primary { primaryID = item.id }
        else if primaryID == item.id { primaryID = nil }
    }

    public mutating func addSubtask(to eventID: UUID, text: String, today: Day,
                                    limits: ContentLimits = .standard) throws -> UUID {
        normalize(today: today)
        guard let eventIndex = items.firstIndex(where: { $0.id == eventID }) else {
            throw CountdownError.eventNotFound
        }
        guard items[eventIndex].subtasks.count < limits.subtasksPerItem else {
            throw CountdownError.subtaskCount(limit: limits.subtasksPerItem)
        }
        let subtask = try Subtask(text: text, limits: limits)
        items[eventIndex].subtasks.append(subtask)
        return subtask.id
    }

    public mutating func editSubtask(
        eventID: UUID,
        subtaskID: UUID,
        text: String,
        today: Day,
        limits: ContentLimits = .standard
    ) throws {
        normalize(today: today)
        guard let eventIndex = items.firstIndex(where: { $0.id == eventID }) else {
            throw CountdownError.eventNotFound
        }
        guard let subtaskIndex = items[eventIndex].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw CountdownError.subtaskNotFound
        }
        var cleaned = items[eventIndex].subtasks[subtaskIndex]
        let maximumLength = max(limits.subtaskTextCharacters, cleaned.text.count)
        cleaned.text = text
        try cleaned.normalizeAndValidate(maximumLength: maximumLength)
        items[eventIndex].subtasks[subtaskIndex] = cleaned
    }

    public mutating func deleteSubtask(eventID: UUID, subtaskID: UUID, today: Day) throws {
        normalize(today: today)
        guard let eventIndex = items.firstIndex(where: { $0.id == eventID }) else {
            throw CountdownError.eventNotFound
        }
        guard items[eventIndex].subtasks.contains(where: { $0.id == subtaskID }) else {
            throw CountdownError.subtaskNotFound
        }
        items[eventIndex].subtasks.removeAll { $0.id == subtaskID }
    }

    public mutating func toggleSubtask(eventID: UUID, subtaskID: UUID, today: Day) throws {
        normalize(today: today)
        guard let eventIndex = items.firstIndex(where: { $0.id == eventID }) else {
            throw CountdownError.eventNotFound
        }
        try items[eventIndex].subtasks.toggleCompletion(id: subtaskID)
    }

    package mutating func reorderSubtask(eventID: UUID, move: SubtaskReorder, to index: Int, today: Day) throws -> Bool {
        guard let eventIndex = items.firstIndex(where: { $0.id == eventID && $0.isAvailable(on: today) }) else {
            throw CountdownError.eventNotFound
        }
        return try items[eventIndex].subtasks.applyReorder(move, to: index)
    }

    public mutating func delete(_ id: UUID, today: Day) {
        items.removeAll { $0.id == id }
        normalize(today: today)
    }

    public static func isEmoji(_ value: String) -> Bool {
        guard value.count == 1 else { return false }
        return value.unicodeScalars.contains { $0.properties.isEmojiPresentation }
            || (value.unicodeScalars.contains { $0.properties.isEmoji }
                && value.unicodeScalars.contains { $0.value == 0xFE0F || $0.value == 0x20E3 })
    }
}

public func automaticEventTitle(for day: Day) -> String {
    switch weekdayNumber(for: day) {
    case 1: return AppText.string("calendar.weekday.sunday")
    case 2: return AppText.string("calendar.weekday.monday")
    case 3: return AppText.string("calendar.weekday.tuesday")
    case 4: return AppText.string("calendar.weekday.wednesday")
    case 5: return AppText.string("calendar.weekday.thursday")
    case 6: return AppText.string("calendar.weekday.friday")
    default: return AppText.string("calendar.weekday.saturday")
    }
}

// These values belong to the persisted JSON contract for older readers.
private let historicalWeekdayTitles = ["Воскресенье", "Понедельник", "Вторник", "Среда", "Четверг", "Пятница", "Суббота"]

func storedAutomaticEventTitle(for day: Day) -> String {
    historicalWeekdayTitles[weekdayNumber(for: day) - 1]
}

private func weekdayNumber(for day: Day) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar.component(.weekday, from: day.date(calendar: calendar))
}

public func dayLabel(_ count: Int) -> String {
    let word: String
    switch AppText.pluralCategory(count) {
    case .one: word = AppText.string("calendar.day.one")
    case .few: word = AppText.string("calendar.day.few")
    case .many: word = AppText.string("calendar.day.many")
    }
    return AppText.string("calendar.day.count", String(count), word)
}

public func countdownLabel(_ count: Int) -> String {
    count == 0 ? AppText.string("calendar.today") : dayLabel(count)
}
