import Darwin
import Foundation

package enum ArchiveFailure: Error, Equatable {
    case invalid, incompatible, unavailable, changed, insufficientSpace, unsafeLocation
    case rollback(backup: URL, profile: URL)
    case reverted(retained: URL)
    case destinationConflict(URL)
}

package struct ArchiveSummary: Codable, Equatable, Sendable {
    package let events: Int
    package let records: Int
    package let tasks: Int
    package let links: Int
    package let images: Int
    package let otherFiles: Int
    package let operations: Int
    package let hasBalance: Bool
    package let bytes: Int64
}

package struct ArchivePreview: Equatable, Sendable {
    package let summary: ArchiveSummary
    package let created: Date
    package let appVersion: String
    package let archiveBytes: Int64
    package let expired: Int
    let identity: String
}

struct ArchiveManifest: Codable {
    let format: String
    let version: Int
    let created: Date
    let appVersion: String
    let summary: ArchiveSummary
}

struct ArchiveAttachment {
    let metadata: EventAttachment
    let collection: StoredAttachmentCollection

    private var identifier: String {
        let group = collection == .events ? "events" : "records"
        return "\(group)/\(metadata.id.uuidString)"
    }

    var key: String { "attachments/\(identifier)" }
    var resourceKey: String { "resources/\(identifier)" }

    // A Mac file can have two content streams, even when the data fork is empty.
    // Never restore arbitrary extended attributes supplied by an archive.
    func resourceSize(at file: URL) throws -> Int64 {
        let length = getxattr(file.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
        if length >= 0 { return Int64(length) }
        guard errno == ENOATTR else { throw ArchiveFailure.unavailable }
        return 0
    }

    func resourceURL(for file: URL) -> URL {
        file.appendingPathComponent("..namedfork/rsrc", isDirectory: false)
    }

    func matches(in root: URL, checksums: [String: String]) throws -> Bool {
        let url = try source(in: root)
        guard try ArchiveContainer.hashFile(url) == checksums[key] else { return false }
        if try resourceSize(at: url) == 0 { return checksums[resourceKey] == nil }
        return try ArchiveContainer.hashFile(resourceURL(for: url)) == checksums[resourceKey]
    }

    func source(in root: URL) throws -> URL {
        let files = AttachmentFiles(repositoryURL: root.appendingPathComponent("countdowns.json"), collection: collection)
        return try files.url(for: metadata)
    }

    // ZIP member paths never become local paths. Only validated model fields are used.
    func create(in root: URL) throws -> URL {
        let folder = root.appendingPathComponent(collection.directoryName, isDirectory: true)
            .appendingPathComponent(metadata.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = folder.appendingPathComponent(EventAttachment.markerName(for: metadata.id))
        try JSONEncoder().encode(metadata).write(to: marker, options: .withoutOverwriting)
        let destination = folder.appendingPathComponent(metadata.name, isDirectory: false)
        try Data().write(to: destination, options: .withoutOverwriting)
        return destination
    }
}

/// Raw JSON is retained, even for a journal written before the current schema.
struct ArchiveSnapshot {
    static let paths = [
        "data/events.json": "countdowns.json",
        "data/records.json": "records.json",
        "data/money.json": "money.json",
        "data/money-balance.json": "money-balance.json",
        "settings/config.yaml": "config.yaml",
        "settings/preferences.json": ".countdown-restore.json"
    ]
    static let balance = "data/money-balance.json"
    static let preferences = "settings/preferences.json"
    static let configuration = "settings/config.yaml"

    let documents: [String: Data]
    let events: CountdownData
    let records: [UndatedRecord]
    let operations: [MoneyOperation]
    let attachments: [ArchiveAttachment]

    init(documents: [String: Data]) throws {
        self.documents = documents
        let decoder = JSONDecoder()
        guard let eventData = documents["data/events.json"], let recordData = documents["data/records.json"],
              let moneyData = documents["data/money.json"], documents[Self.preferences] != nil,
              documents[Self.configuration] != nil else { throw ArchiveFailure.invalid }
        events = try decoder.decode(CountdownData.self, from: eventData)
        records = try decoder.decode([UndatedRecord].self, from: recordData)
        operations = try decoder.decode([MoneyOperation].self, from: moneyData)
        guard Set(events.items.map(\.id)).count == events.items.count,
              Set(records.map(\.id)).count == records.count,
              Set(operations.map(\.id)).count == operations.count,
              events.items.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw ArchiveFailure.invalid
        }
        if let primary = events.primaryID, !events.items.contains(where: { $0.id == primary }) { throw ArchiveFailure.invalid }
        try events.validateContentForPersistence()
        for record in records { try record.validateStoredValue() }
        if let data = documents[Self.balance] {
            let checkpoint = try decoder.decode(MoneyBalanceCheckpoint.self, from: data)
            // Reconciled IDs can refer to since-deleted operations.
            guard Set(checkpoint.reconciledOperationIDs).count == checkpoint.reconciledOperationIDs.count else {
                throw ArchiveFailure.invalid
            }
        }
        let eventFiles = try events.attachmentMetadata()
        let recordFiles = try validatedAttachmentMetadata(records.map(\.attachments), allowsSharedReferences: false)
        let all = eventFiles.values.map { ArchiveAttachment(metadata: $0, collection: .events) }
            + recordFiles.values.map { ArchiveAttachment(metadata: $0, collection: .records) }
        attachments = all.sorted { $0.key < $1.key }
    }

    func summary(bytes: Int64) -> ArchiveSummary {
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "avif", "dng"]
        let photos = attachments.reduce(0) { count, file in
            count + (imageExtensions.contains((file.metadata.name as NSString).pathExtension.lowercased()) ? 1 : 0)
        }
        return ArchiveSummary(events: events.items.count, records: records.count,
            tasks: events.items.reduce(0) { $0 + $1.subtasks.count } + records.reduce(0) { $0 + $1.subtasks.count },
            links: events.items.reduce(0) { $0 + $1.links.count } + records.reduce(0) { $0 + $1.links.count },
            images: photos, otherFiles: attachments.count - photos, operations: operations.count,
            hasBalance: documents[Self.balance] != nil, bytes: bytes)
    }
}
