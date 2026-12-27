import Darwin
import Foundation

/// Immutable representation of the state visible when the user requests an archive.
package struct ArchiveProfile: Sendable {
    package let preferences: Data
    package let events: CountdownData
    package let records: [UndatedRecord]
    package let operations: [MoneyOperation]
    package let balance: Decimal?

    package init(preferences: Data, events: CountdownData, records: [UndatedRecord],
                 operations: [MoneyOperation], balance: Decimal?) {
        self.preferences = preferences
        self.events = events
        self.records = records
        self.operations = operations
        self.balance = balance
    }
}

package struct ArchiveRestoration: Sendable {
    package let recovery: URL
    package let preferences: Data
    package let retainedChanges: URL?
}

/// One synchronous operation per actor turn. Never hold a profile lock while waiting for UI.
package actor CountdownArchive {
    package typealias SettingsCheck = @Sendable (Data, Data) throws -> Void
    package static let pendingSettings = ".countdown-restore.json"
    private static let undoFile = ".countdown-undo.json"

    // Local to the profile. An export over the same path replaces the inode even when
    // the ZIP bytes happen to be identical. In-place edits invalidate the digest.
    private struct UndoReceipt: Codable, Equatable {
        let id: UUID
        let inode: UInt64
        let digest: String

        func encoded() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(self)
        }

        static func read(_ bytes: Data) throws -> Self {
            guard let receipt = try? JSONDecoder().decode(Self.self, from: bytes),
                  receipt.digest.utf8.count == 64, receipt.digest.allSatisfy(\.isHexDigit),
                  try receipt.encoded() == bytes else { throw ArchiveFailure.unavailable }
            return receipt
        }
    }

    private let directory: URL
    private let appVersion: String
    private let validate: SettingsCheck
    private let exchangeDirectories: @Sendable (URL, URL) throws -> Void
    private let moveBackup: @Sendable (URL, URL) -> Bool
    private let manager = FileManager.default
    private let capacity: @Sendable (URL) throws -> Int64

    package init(directory: URL, appVersion: String, validate: @escaping SettingsCheck,
                 exchange: @escaping @Sendable (URL, URL) throws -> Void = { live, staged in
                     guard renamex_np(live.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
                         throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                     }
                 },
                 moveBackup: @escaping @Sendable (URL, URL) -> Bool = { from, to in
                     renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0
                 },
                 capacity: @escaping @Sendable (URL) throws -> Int64 = { url in
                     let values = try FileManager.default.attributesOfFileSystem(forPath: url.path)
                     guard let bytes = values[.systemFreeSize] as? NSNumber else { throw ArchiveFailure.unavailable }
                     return bytes.int64Value
                 }) {
        self.directory = directory.standardizedFileURL
        self.appVersion = appVersion
        self.validate = validate
        self.capacity = capacity
        self.moveBackup = moveBackup
        self.exchangeDirectories = exchange
    }

    package func estimate(_ profile: ArchiveProfile) throws -> ArchiveSummary {
        let snapshot = try current(profile)
        return try summary(snapshot)
    }

    package func export(_ profile: ArchiveProfile, to destination: URL) throws -> ArchivePreview {
        try requireExternal(destination)
        return try locked {
            try publish(current(profile), at: destination).preview
        }
    }

    package func inspect(_ source: URL) throws -> ArchivePreview {
        try requireExternal(source)
        let archive = try read(source)
        try archive.verifyFiles()
        return archive.preview
    }

    package func undoCandidate() throws -> (url: URL, preview: ArchivePreview)? {
        try Task.checkCancellation()
        do {
            guard let bytes = try receiptData(in: directory) else { return nil }
            let receipt = try UndoReceipt.read(bytes)
            let url = backupURL(receipt.id)
            try requireBackupDirectory()
            let preview = try inspect(url)
            try verifyBackup(receipt)
            guard try receiptData(in: directory) == bytes else { return nil }
            return (url, preview)
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    package func restore(_ source: URL, confirmed: ArchivePreview, replacing profile: ArchiveProfile,
                         undo: Bool = false) throws -> ArchiveRestoration {
        try requireExternal(source)
        return try locked {
            let originalReceipt = try receiptData(in: directory)
            // A foreign file occupying our reserved name must never be discarded.
            let prior = try originalReceipt.map(UndoReceipt.read)
            if undo {
                guard let prior, source == backupURL(prior.id) else { throw ArchiveFailure.changed }
                try verifyBackup(prior)
            }
            let imported = try read(source)
            guard confirmed == imported.preview else { throw ArchiveFailure.changed }
            let current = try current(profile)
            let oldSize = try requiredBytes(summary(current), installing: false)
            let newSize = try requiredBytes(imported.preview.summary, installing: true)
            let parent = directory.deletingLastPathComponent()
            let free = try capacity(parent)
            guard free >= oldSize, free - oldSize >= newSize else { throw ArchiveFailure.insufficientSpace }
            let stage = try temporaryFolder(in: parent)
            var canRemove = true
            defer { if canRemove { try? manager.removeItem(at: stage) } }
            try stageDocuments(imported, in: stage)
            try imported.verifyFiles(writingTo: stage)
            try imported.verifyInstalled(at: stage)

            try ensurePrivateDirectory(backups)
            let id = UUID()
            let recovery = backupURL(id)
            let safety = try publish(current, at: recovery, undoID: id)
            guard let next = safety.receipt else { throw ArchiveFailure.changed }
            var keepRecovery = false
            defer {
                if !keepRecovery { discardBackup(next) }
            }
            let previous = try read(recovery)
            guard previous.preview == safety.preview else { throw ArchiveFailure.changed }
            let newReceipt = try next.encoded()
            try newReceipt.write(to: stage.appendingPathComponent(Self.undoFile), options: .withoutOverwriting)
            try preserveAuxiliaryFiles(current, at: stage)

            func verifyRecovery(old: URL, new: URL) throws {
                try verifyBackup(next)
                if undo, let prior { try verifyBackup(prior) }
                guard try receiptData(in: old) == originalReceipt, try receiptData(in: new) == newReceipt else {
                    throw ArchiveFailure.changed
                }
            }
            try verifyRecovery(old: directory, new: stage)
            try Task.checkCancellation()

            func verifyDisplaced() throws {
                for kind in [StoredAttachmentCollection.events, .records] {
                    let root = stage.appendingPathComponent(kind.directoryName)
                    if try attributes(root) != nil {
                        try checkAttachmentTree(root, files: current.attachments.filter { $0.collection == kind })
                    }
                }
                try verifyOriginal(current, at: stage, checksums: previous.checksums)
                try verifyAuxiliaryFiles(displaced: stage)
                guard try receiptData(in: stage) == originalReceipt else { throw ArchiveFailure.changed }
            }

            // Both directories are siblings. A process interruption leaves exactly one complete
            // profile at the live URL. Both local receipts move with their data.
            try exchangeDirectories(directory, stage)
            do {
                try imported.verifyInstalled(at: directory)
                try previous.verifyFiles()
                guard try read(recovery).preview == safety.preview else { throw ArchiveFailure.changed }
                try verifyRecovery(old: stage, new: directory)
                try verifyDisplaced()
            } catch {
                // After publication the new tree may contain writes from another
                // process. On either rollback outcome it is unsafe to delete a tree.
                canRemove = false
                do { try exchangeDirectories(directory, stage) } catch {
                    keepRecovery = true
                    throw ArchiveFailure.rollback(backup: recovery, profile: stage)
                }
                throw ArchiveFailure.reverted(retained: stage)
            }
            keepRecovery = true
            if let prior {
                discardBackup(prior)
                // Retiring a large archive takes time. An editor may still have a writable
                // handle to the old profile. After commit, retain any such edits separately.
                do { try verifyDisplaced() } catch { canRemove = false }
            }
            return ArchiveRestoration(recovery: recovery, preferences: imported.snapshot.documents[ArchiveSnapshot.preferences] ?? Data(),
                                      retainedChanges: canRemove ? nil : stage)
        }
    }

    private var backups: URL {
        directory.deletingLastPathComponent().appendingPathComponent(directory.lastPathComponent + " Backups", isDirectory: true)
    }

    private func backupURL(_ id: UUID) -> URL {
        backups.appendingPathComponent("Before Restore - \(id.uuidString).countdown", isDirectory: false)
    }

    private func receiptData(in root: URL) throws -> Data? {
        guard try attributes(root)?[.type] as? FileAttributeType == .typeDirectory else { throw ArchiveFailure.unsafeLocation }
        let url = root.appendingPathComponent(Self.undoFile)
        guard let item = try attributes(url) else { return nil }
        guard try regularSize(item) <= 4096, hasNoResourceFork(url) else { throw ArchiveFailure.unavailable }
        return try Data(contentsOf: url)
    }

    private func requireBackupDirectory() throws {
        guard try attributes(backups)?[.type] as? FileAttributeType == .typeDirectory else { throw ArchiveFailure.unsafeLocation }
    }

    // Neither file type we generate here has a resource fork. Treat extra content
    // or an unreadable attribute as a loss of ownership, including during cleanup.
    private func hasNoResourceFork(_ url: URL) -> Bool {
        let length = getxattr(url.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
        return length == 0 || (length < 0 && errno == ENOATTR)
    }

    private func fingerprint(_ id: UUID, at url: URL) throws -> UndoReceipt {
        let item = try attributes(url)
        _ = try regularSize(item)
        guard let inode = item?[.systemFileNumber] as? NSNumber,
              (item?[.referenceCount] as? NSNumber)?.intValue == 1 else { throw ArchiveFailure.unsafeLocation }
        let digest = try ArchiveContainer.hashFile(url)
        let after = try attributes(url)
        guard hasNoResourceFork(url), after?[.systemFileNumber] as? NSNumber == inode,
              (after?[.modificationDate] as? Date) == (item?[.modificationDate] as? Date) else { throw ArchiveFailure.changed }
        return UndoReceipt(id: id, inode: inode.uint64Value, digest: digest)
    }

    private func verifyBackup(_ receipt: UndoReceipt) throws {
        try requireBackupDirectory()
        let url = backupURL(receipt.id)
        try requireExternal(url)
        guard try fingerprint(receipt.id, at: url) == receipt else { throw ArchiveFailure.changed }
    }

    private func discardBackup(_ receipt: UndoReceipt) {
        // Claim a unique name before unlinking. A replacement arriving during verification
        // must stay intact, and a failed cleanup must never undo an accepted installation.
        guard (try? verifyBackup(receipt)) != nil else { return }
        let old = backupURL(receipt.id)
        let held = backupURL(UUID())
        guard moveBackup(old, held) else { return }
        if (try? requireBackupDirectory()) != nil, (try? fingerprint(receipt.id, at: held)) == receipt,
           unlink(held.path) == 0 { return }
        _ = renamex_np(held.path, old.path, UInt32(RENAME_EXCL))
    }

    private func current(_ profile: ArchiveProfile) throws -> ArchiveSnapshot {
        var docs = [ArchiveSnapshot.preferences: profile.preferences]
        for (key, name) in ArchiveSnapshot.paths where key != ArchiveSnapshot.preferences {
            let url = directory.appendingPathComponent(name)
            if let attributes = try attributes(url) {
                let length = try regularSize(attributes)
                guard length <= ArchiveContainer.maxDocument else { throw ArchiveFailure.unavailable }
                docs[key] = try Data(contentsOf: url)
            } else if key == "data/events.json" {
                docs[key] = try JSONEncoder().encode(CountdownData())
            } else if key == "data/records.json" || key == "data/money.json" {
                docs[key] = Data("[]".utf8)
            } else if key != ArchiveSnapshot.balance {
                throw ArchiveFailure.unavailable
            }
        }
        let snapshot = try ArchiveSnapshot(documents: docs)
        try checkSettings(snapshot)
        let checkpoint = try docs[ArchiveSnapshot.balance].map { try JSONDecoder().decode(MoneyBalanceCheckpoint.self, from: $0) }
        guard profile.events == snapshot.events, profile.records == snapshot.records,
              profile.operations == snapshot.operations, profile.balance == checkpoint?.balance(for: snapshot.operations) else {
            throw ArchiveFailure.changed
        }
        return snapshot
    }

    private func checkSettings(_ snapshot: ArchiveSnapshot) throws {
        guard let prefs = snapshot.documents[ArchiveSnapshot.preferences],
              let yaml = snapshot.documents[ArchiveSnapshot.configuration] else { throw ArchiveFailure.invalid }
        try validate(prefs, yaml)
    }

    private func summary(_ snapshot: ArchiveSnapshot) throws -> ArchiveSummary {
        var bytes = snapshot.documents.values.reduce(Int64.zero) { $0 + Int64($1.count) }
        for file in snapshot.attachments {
            try Task.checkCancellation()
            let url = try file.source(in: directory)
            for length in try [regularSize(attributes(url)), file.resourceSize(at: url)] {
                guard length <= Int64.max - bytes else { throw ArchiveFailure.insufficientSpace }
                bytes += length
            }
        }
        return snapshot.summary(bytes: bytes)
    }

    private func read(_ url: URL) throws -> ArchiveContainer.Reader {
        let size = try regularSize(attributes(url))
        let reader = try ArchiveContainer.Reader(url: url, size: size, today: Day(Date()))
        try checkSettings(reader.snapshot)
        return reader
    }

    private func requiredBytes(_ summary: ArchiveSummary, installing: Bool) throws -> Int64 {
        // Allow for both ZIP headers, checksum records and the manifest. Each restored
        // attachment also needs a directory, a marker and filesystem block rounding.
        let members = Int64(summary.images + summary.otherFiles)
        let overhead = 65_536 + members * (installing ? 16_384 : 1_024)
        guard summary.bytes <= Int64.max - overhead else { throw ArchiveFailure.insufficientSpace }
        return summary.bytes + overhead
    }

    private func existingDigest(_ url: URL) throws -> String? {
        guard let item = try attributes(url) else { return nil }
        _ = try regularSize(item)
        return try ArchiveContainer.hashFile(url)
    }

    private func publish(_ snapshot: ArchiveSnapshot, at destination: URL,
                         undoID: UUID? = nil) throws -> (preview: ArchivePreview, receipt: UndoReceipt?) {
        let parent = destination.deletingLastPathComponent()
        let previous = undoID == nil ? try existingDigest(destination) : nil
        let estimate = try summary(snapshot)
        guard try capacity(parent) >= requiredBytes(estimate, installing: false) else { throw ArchiveFailure.insufficientSpace }
        let work = try temporaryFolder(in: parent)
        var removeWork = true
        defer { if removeWork { try? manager.removeItem(at: work) } }
        let temporary = work.appendingPathComponent("snapshot.countdown")
        try ArchiveContainer.write(snapshot, root: directory, summary: estimate, appVersion: appVersion, to: temporary)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        try ArchiveContainer.seal(temporary)
        let reader = try read(temporary)
        try reader.verifyFiles()
        guard reader.snapshot.documents == snapshot.documents else { throw ArchiveFailure.changed }
        try verifyOriginal(snapshot, at: directory, checksums: reader.checksums)
        let receipt = try undoID.map { try fingerprint($0, at: temporary) }
        try Task.checkCancellation()
        if undoID != nil { try requireBackupDirectory() }
        try requireExternal(destination)
        if let previous {
            guard try existingDigest(destination) == previous else { throw ArchiveFailure.changed }
            guard renamex_np(temporary.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            do {
                guard try existingDigest(temporary) == previous else { throw ArchiveFailure.changed }
            } catch {
                guard renamex_np(temporary.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                    removeWork = false
                    throw ArchiveFailure.destinationConflict(temporary)
                }
                throw error
            }
        } else if renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            if errno == EEXIST { throw ArchiveFailure.changed }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return (reader.preview, receipt)
    }

    private func verifyOriginal(_ snapshot: ArchiveSnapshot, at root: URL, checksums: [String: String]) throws {
        // Recheck live content, including files the user may have edited outside the app.
        for (key, file) in ArchiveSnapshot.paths where key != ArchiveSnapshot.preferences {
            let url = root.appendingPathComponent(file)
            if try attributes(url) != nil {
                guard try Data(contentsOf: url) == snapshot.documents[key] else { throw ArchiveFailure.changed }
            } else if key == ArchiveSnapshot.configuration || (key == ArchiveSnapshot.balance && snapshot.documents[key] != nil)
                        || (key == "data/events.json" && !snapshot.events.items.isEmpty)
                        || (key == "data/records.json" && !snapshot.records.isEmpty)
                        || (key == "data/money.json" && !snapshot.operations.isEmpty) {
                throw ArchiveFailure.changed
            }
        }
        for file in snapshot.attachments {
            guard try file.matches(in: root, checksums: checksums) else {
                throw ArchiveFailure.changed
            }
        }
    }

    private func stageDocuments(_ input: ArchiveContainer.Reader, in stage: URL) throws {
        for (key, file) in ArchiveSnapshot.paths {
            guard let bytes = input.snapshot.documents[key] else { continue }
            try bytes.write(to: stage.appendingPathComponent(file), options: .withoutOverwriting)
        }
    }

    private func preserveAuxiliaryFiles(_ snapshot: ArchiveSnapshot, at stage: URL) throws {
        let known = Set(ArchiveSnapshot.paths.values).union([Self.undoFile])
        for item in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let name = item.lastPathComponent
            if name == Self.pendingSettings { throw ArchiveFailure.unavailable }
            if known.contains(name) { continue }
            if let kind = [StoredAttachmentCollection.events, .records].first(where: { $0.directoryName == name }) {
                try checkAttachmentTree(item, files: snapshot.attachments.filter { $0.collection == kind })
            } else {
                // Local files are not part of the archive. Keep their inodes so writes
                // through an open handle survive the exchange, including the active log.
                try manager.linkItem(at: item, to: stage.appendingPathComponent(name))
            }
        }
    }

    private func verifyAuxiliaryFiles(displaced: URL) throws {
        let managed = Set(ArchiveSnapshot.paths.values).union(["Attachments", "RecordAttachments", Self.undoFile])
        func inventory(_ root: URL) throws -> [String: UInt64] {
            var result: [String: UInt64] = [:]
            func walk(_ folder: URL, prefix: String) throws {
                for file in try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    let name = file.lastPathComponent
                    if prefix.isEmpty && managed.contains(name) { continue }
                    let key = prefix + name
                    guard let info = try attributes(file) else { throw ArchiveFailure.changed }
                    if info[.type] as? FileAttributeType == .typeDirectory {
                        result[key] = 0
                        try walk(file, prefix: key + "/")
                    } else {
                        guard info[.type] as? FileAttributeType == .typeRegular,
                              let inode = info[.systemFileNumber] as? NSNumber else { throw ArchiveFailure.unsafeLocation }
                        result[key] = inode.uint64Value
                    }
                }
            }
            try walk(root, prefix: "")
            return result
        }
        guard try inventory(displaced) == inventory(directory) else { throw ArchiveFailure.changed }
    }

    private func checkAttachmentTree(_ root: URL, files: [ArchiveAttachment]) throws {
        guard try attributes(root)?[.type] as? FileAttributeType == .typeDirectory else { throw ArchiveFailure.unsafeLocation }
        var expected = Set<String>()
        for file in files {
            let id = file.metadata.id
            expected.insert(id.uuidString)
            try checkContents(root.appendingPathComponent(id.uuidString),
                              expected: [file.metadata.name, EventAttachment.markerName(for: id)])
        }
        try checkContents(root, expected: expected)
    }

    private func checkContents(_ folder: URL, expected: Set<String>) throws {
        guard try attributes(folder)?[.type] as? FileAttributeType == .typeDirectory else { throw ArchiveFailure.unsafeLocation }
        var actual = Set(try manager.contentsOfDirectory(atPath: folder.path))
        if !expected.contains(".DS_Store"), actual.contains(".DS_Store") {
            _ = try regularSize(attributes(folder.appendingPathComponent(".DS_Store")))
            actual.remove(".DS_Store")
        }
        guard actual == expected else { throw ArchiveFailure.unavailable }
    }

    private func locked<T>(_ action: () throws -> T) throws -> T {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw ArchiveFailure.unavailable }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw ArchiveFailure.changed }
        return try action()
    }

    private func temporaryFolder(in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(".countdown-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    private func ensurePrivateDirectory(_ url: URL) throws {
        if let existing = try attributes(url) {
            guard existing[.type] as? FileAttributeType == .typeDirectory else { throw ArchiveFailure.unsafeLocation }
        } else {
            try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
    }

    private func requireExternal(_ url: URL) throws {
        let profile = directory.resolvingSymlinksInPath().path
        let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let actual = parent.appendingPathComponent(url.lastPathComponent, isDirectory: false).path
        guard EventAttachment.isLocalFileSource(url), url.pathExtension.lowercased() == "countdown",
              actual.lowercased() != profile.lowercased(), !actual.lowercased().hasPrefix(profile.lowercased() + "/") else { throw ArchiveFailure.unsafeLocation }
        if let found = try attributes(url) { _ = try regularSize(found) }
    }

    private func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try manager.attributesOfItem(atPath: url.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }

    private func regularSize(_ item: [FileAttributeKey: Any]?) throws -> Int64 {
        guard item?[.type] as? FileAttributeType == .typeRegular,
              let size = item?[.size] as? NSNumber, size.int64Value >= 0 else { throw ArchiveFailure.unavailable }
        return size.int64Value
    }
}
