import CountdownCore
import CryptoKit
import Darwin
import Foundation
import ZIPFoundation

private func rejected(_ action: () async throws -> Void) async {
    do {
        try await action()
        preconditionFailure("Unsafe operation was accepted")
    } catch {}
}

private let settingsData = Data("preferences".utf8)
private let configData = Data("version: 1\n".utf8)

private func checkSettings(_ preferences: Data, _ yaml: Data) throws {
    guard preferences == settingsData, yaml == configData else { throw ArchiveFailure.invalid }
}

private func engine(_ directory: URL) -> CountdownArchive {
    CountdownArchive(directory: directory, appVersion: "1.45.0", validate: { try checkSettings($0, $1) })
}

private func files(_ root: URL) throws -> [String: Data] {
    var result: [String: Data] = [:]
    for name in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
        let url = root.appendingPathComponent(name)
        if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            result[name] = try Data(contentsOf: url)
        }
    }
    return result
}

private func seedProfile(_ root: URL) async throws -> ArchiveProfile {
    let manager = FileManager.default
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    try configData.write(to: root.appendingPathComponent("config.yaml"))
    let storage = CountdownRepository(fileURL: root.appendingPathComponent("countdowns.json"))
    let first = UUID(), second = UUID()
    try await storage.beginAttachmentDraft(first)
    try await storage.beginAttachmentDraft(second, in: .records)
    let image = root.deletingLastPathComponent().appendingPathComponent("Фото одного дня.png")
    let original = Data(repeating: 89, count: 1_100_007)
    try original.write(to: image)
    let picture = try await storage.importAttachment(from: image, draftID: first)
    try Data("second picture".utf8).write(to: image)
    let other = try await storage.importAttachment(from: image, draftID: second)
    let empty = root.deletingLastPathComponent().appendingPathComponent("zero.bin")
    try Data().write(to: empty)
    let zero = try await storage.importAttachment(from: empty, draftID: first)
    let today = Day(Date())
    let link = EventLink(name: "Сайт", address: "https://example.org/a?q=5")
    let tasks = [try Subtask(text: "✅", isCompleted: true), try Subtask(text: "second")]
    let item = Countdown(title: "Поездка", note: "notes", date: today, emoji: "💡", subtasks: tasks,
                         showsWeather: true, keepsAfterDate: true, attachments: [picture, zero], links: [link])
    var data = CountdownData()
    data.items = [item]
    data.primaryID = item.id
    _ = try await storage.save(data, revision: 1)
    let records = [UndatedRecord(title: "Запись", note: "Заметка", subtasks: tasks, attachments: [other], links: [link]),
                   UndatedRecord(title: "Second")]
    try await storage.saveRecords(records)
    try await storage.discardAttachmentDraft(first)
    try await storage.discardAttachmentDraft(second)
    // The current bytes may differ from the original metadata after an external edit.
    let file = try await storage.attachmentURL(for: picture)
    try (original + Data("edited".utf8)).write(to: file)
    let money = MoneyRepository(fileURL: root.appendingPathComponent("money.json"))
    _ = try await money.load()
    let spent = try MoneyOperation(kind: .expense, day: today, amount: 18_798, note: "Еда")
    let received = try MoneyOperation(kind: .income, day: today, amount: 13_999, note: "еда")
    try await money.save([spent])
    try await money.saveBalance(500_000, on: today)
    let amount = try await money.save([received, spent])
    precondition(amount == 513_999)
    return ArchiveProfile(preferences: settingsData, events: data, records: records,
                          operations: [received, spent], balance: amount)
}

func testCountdownArchive() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveChecks-\(UUID().uuidString)")
    let manager = FileManager.default
    defer { try? manager.removeItem(at: root) }
    let a = root.appendingPathComponent("first")
    let b = root.appendingPathComponent("clean")
    let profile = try await seedProfile(a)
    do {
        let lease = try ArchiveProfileLease(directory: a)
        try withExtendedLifetime(lease) {
            do {
                _ = try ArchiveProfileLease(directory: a)
                preconditionFailure("Second writer admitted")
            } catch ArchiveFailure.changed {}
        }
    }
    _ = try ArchiveProfileLease(directory: a)
    let producer = engine(a)
    let file = root.appendingPathComponent("Проверка.countdown")
    try await checkResourceForks(root, profile: profile, source: a)
    let before = try files(a)
    let estimate = try await producer.estimate(profile)
    precondition(estimate.images == 2 && estimate.otherFiles == 1 && estimate.events == 1 && estimate.records == 2)
    precondition(estimate.links == 2 && estimate.tasks == 4 && estimate.operations == 2 && estimate.hasBalance)
    let exported = try await producer.export(profile, to: file)
    let original = try Data(contentsOf: file)
    let after = try files(a)
    precondition(exported.summary == estimate && before == after)
    let consumer = engine(b)
    try manager.createDirectory(at: b, withIntermediateDirectories: true)
    let empty = ArchiveProfile(preferences: settingsData, events: CountdownData(), records: [], operations: [], balance: nil)
    try configData.write(to: b.appendingPathComponent("config.yaml"))
    let sentinel = b.appendingPathComponent("local-only.txt")
    let logs = b.appendingPathComponent("Logs")
    try manager.createDirectory(at: logs, withIntermediateDirectories: false)
    try Data("live".utf8).write(to: logs.appendingPathComponent("countdown.log"))
    try Data("preserve".utf8).write(to: sentinel)
    let untouched = try files(b)
    let preview = try await consumer.inspect(file)
    let afterPreview = try files(b)
    precondition(preview == exported && untouched == afterPreview)
    let low = CountdownArchive(directory: b, appVersion: "1", validate: { try checkSettings($0, $1) }, capacity: { _ in 12 })
    await rejected { _ = try await low.restore(file, confirmed: preview, replacing: empty) }
    await rejected { _ = try await low.export(empty, to: file) }
    await rejected { _ = try await consumer.export(empty, to: b.appendingPathComponent("inside.countdown")) }
    await rejected { _ = try await producer.export(empty, to: file) }
    let unchanged = try Data(contentsOf: file)
    precondition(unchanged == original)
    try await checkBrokenInputs(file, original: original, preview: preview, consumer: consumer, empty: empty)
    let prior = try files(b)
    precondition(prior == untouched)
    try await checkRecoveryFailures(under: root, source: file, preview: preview, empty: empty)
    try await checkExpiry(in: root)
    try await checkUndo(original: a, profile: profile, emptyDirectory: b, empty: empty)
    try await verifyFinderMetadata(root: root, source: file, preview: preview, empty: empty)
    try await verifyPublicationRaces(directory: b, archive: file, empty: empty)
    try await verifyRollback(target: b, source: file, preview: preview, profile: empty)
    let restoration = try await consumer.restore(file, confirmed: preview, replacing: empty)
    let rollback = try await consumer.inspect(restoration.recovery)
    precondition(rollback.summary.events == 0 && !rollback.summary.hasBalance)
    precondition(restoration.preferences == settingsData)
    let stored = try files(b)
    for (path, bytes) in before {
        if path.hasPrefix("Attachments/") || path.hasPrefix("RecordAttachments/") {
            if path.contains(".countdown-attachment-") { continue }
        }
        precondition(stored[path] == bytes, "Different bytes in \(path)")
    }
    precondition(stored["local-only.txt"] == untouched["local-only.txt"])
    let restored = CountdownRepository(fileURL: b.appendingPathComponent("countdowns.json"))
    let events = try await restored.load()
    let records = try await restored.loadRecords()
    let journal = try await MoneyRepository(fileURL: b.appendingPathComponent("money.json")).loadJournal()
    precondition(events == profile.events && records == profile.records)
    precondition(journal.currentBalance == profile.balance && journal.operations == profile.operations)
    for item in events.items.flatMap(\.attachments) { _ = try await restored.attachmentURL(for: item) }
    for item in records.flatMap(\.attachments) { _ = try await restored.attachmentURL(for: item, in: .records) }
    try manager.removeItem(at: b.appendingPathComponent(CountdownArchive.pendingSettings))
    let swapped = try await consumer.restore(restoration.recovery, confirmed: rollback, replacing: profile)
    let saved = try await consumer.inspect(swapped.recovery)
    precondition(saved.summary == exported.summary)
    let recovered = try files(b)
    precondition(recovered["money-balance.json"] == nil && recovered["local-only.txt"] == untouched["local-only.txt"])
    let old = CountdownRepository(fileURL: b.appendingPathComponent("countdowns.json"))
    let removedEvents = try await old.load()
    let removedRecords = try await old.loadRecords()
    let removedJournal = try await MoneyRepository(fileURL: b.appendingPathComponent("money.json")).loadJournal()
    precondition(removedEvents.items.isEmpty && removedEvents.primaryID == nil && removedRecords.isEmpty)
    precondition(removedJournal.operations.isEmpty && removedJournal.currentBalance == nil)
    precondition(!recovered.keys.contains { $0.hasPrefix("Attachments/") || $0.hasPrefix("RecordAttachments/") })
    let attachment = try await CountdownRepository(fileURL: a.appendingPathComponent("countdowns.json")).load().items[0].attachments[0]
    let source = a.appendingPathComponent("Attachments/\(attachment.id.uuidString)/\(attachment.name)")
    try manager.removeItem(at: source)
    await rejected { _ = try await producer.export(profile, to: file) }
    try manager.createSymbolicLink(at: source, withDestinationURL: sentinel)
    await rejected { _ = try await producer.export(profile, to: file) }
    let surviving = try Data(contentsOf: file)
    precondition(surviving == original)
    try await checkProcessInterruption(root, profile: profile)
    print("PASS Countdown Archive: real ZIP, every model, wide binary, same-name attachments, exact balance, recovery, corruption, unsafe files and capacity")
}

private func checkUndo(original: URL, profile: ArchiveProfile, emptyDirectory: URL, empty: ArchiveProfile) async throws {
    typealias Candidate = (url: URL, preview: ArchivePreview)
    let manager = FileManager.default
    let root = original.deletingLastPathComponent()
    let target = root.appendingPathComponent("undo")
    let backups = root.appendingPathComponent("undo Backups")
    try manager.copyItem(at: original, to: target)
    try manager.createDirectory(at: backups, withIntermediateDirectories: false)
    let originalFiles = try files(target)
    let full = try await engine(target).estimate(profile)
    // A manual export can look exactly like an automatic backup. Only the saved reference identifies it.
    let manual = backups.appendingPathComponent("Before Restore - \(UUID().uuidString).countdown")
    let blank = try await engine(emptyDirectory).export(empty, to: manual)
    var retained = try files(backups)
    let initial = try await engine(target).undoCandidate()
    precondition(initial == nil)

    let collision = target.appendingPathComponent(".countdown-undo.json")
    let foreign = Data("unrelated local file".utf8)
    try foreign.write(to: collision, options: .withoutOverwriting)
    await rejected { _ = try await engine(target).restore(manual, confirmed: blank, replacing: profile) }
    let kept = try Data(contentsOf: collision)
    precondition(kept == foreign, "Never overwrite unrecognized data at the receipt path")
    try manager.removeItem(at: collision)

    func restart(_ result: ArchiveRestoration, previous: ArchiveSummary) async throws -> Candidate {
        let receipt = target.appendingPathComponent(CountdownArchive.pendingSettings)
        let preferences = try Data(contentsOf: receipt)
        precondition(preferences == settingsData && result.preferences == preferences)
        try manager.removeItem(at: receipt)
        let relaunched = engine(target)
        guard let candidate = try await relaunched.undoCandidate() else { preconditionFailure("Missing undo after restart") }
        let inspected = try await relaunched.inspect(result.recovery)
        precondition(candidate.url == result.recovery && candidate.preview == inspected && inspected.summary == previous)
        var contents = try files(backups)
        let current = contents.removeValue(forKey: candidate.url.lastPathComponent)
        precondition(current != nil && contents == retained, "Keep only the current automatic copy and untouched user files")
        return candidate
    }

    func refuse(_ candidate: Candidate, replacing live: ArchiveProfile, expecting valid: Candidate?,
                using service: CountdownArchive) async throws {
        let before = try files(target)
        let copies = try files(backups)
        let available = try await service.undoCandidate()
        precondition(available?.url == valid?.url && available?.preview == valid?.preview)
        await rejected { _ = try await service.restore(candidate.url, confirmed: candidate.preview, replacing: live, undo: true) }
        let after = try files(target)
        let surviving = try files(backups)
        precondition(after == before && surviving == copies, "Rejected undo changed the profile or the saved copies")
    }

    let installed = try await engine(target).restore(manual, confirmed: blank, replacing: profile)
    let first = try await restart(installed, previous: full)
    let firstBytes = try Data(contentsOf: first.url)
    for name in ["external.txt", ".countdown-undo.json"] {
        let late = Data("written in the new profile after exchange".utf8)
        let competing = CountdownArchive(directory: target, appVersion: "1", validate: { try checkSettings($0, $1) },
            exchange: { live, stage in
                let installing = FileManager.default.fileExists(atPath: stage.appendingPathComponent(CountdownArchive.pendingSettings).path)
                guard renamex_np(live.path, stage.path, UInt32(RENAME_SWAP)) == 0 else { throw ArchiveFailure.unavailable }
                if installing { try late.write(to: live.appendingPathComponent(name), options: .atomic) }
            })
        let before = try files(target)
        let saved = try files(backups)
        do {
            _ = try await competing.restore(first.url, confirmed: first.preview, replacing: empty, undo: true)
            preconditionFailure("Unexpected write must trigger rollback")
        } catch let ArchiveFailure.reverted(retained) {
            let recovered = try Data(contentsOf: retained.appendingPathComponent(name))
            let after = try files(target)
            let surviving = try files(backups)
            let available = try await engine(target).undoCandidate()
            precondition(recovered == late && before == after && saved == surviving && available?.preview == first.preview)
        }
    }
    print("PASS archive undo rollback: post-exchange writes retained outside the restored original and undo remains available")
    let beforeFailure = try files(backups)
    try await verifyRollback(target: target, source: first.url, preview: first.preview, profile: empty)
    let afterFailure = try files(backups)
    precondition(afterFailure == beforeFailure, "A rolled-back exchange must retain the last successful backup")

    let eventsURL = target.appendingPathComponent("countdowns.json")
    let recordsURL = target.appendingPathComponent("records.json")
    let blankRecords = try Data(contentsOf: recordsURL)
    let afterImport = UndatedRecord(title: "Created after import", note: "Save this edit too")
    try await CountdownRepository(fileURL: eventsURL).saveRecords([afterImport])
    let editedBytes = try Data(contentsOf: recordsURL)
    let edited = ArchiveProfile(preferences: settingsData, events: CountdownData(), records: [afterImport],
                                operations: [], balance: nil)
    let editedSummary = try await engine(target).estimate(edited)
    let openFile = try FileHandle(forWritingTo: target.appendingPathComponent("config.yaml"))
    let lateEdit = Data("external edit during rotation".utf8)
    let service = CountdownArchive(directory: target, appVersion: "1", validate: { try checkSettings($0, $1) },
        moveBackup: { old, held in
            guard renamex_np(old.path, held.path, UInt32(RENAME_EXCL)) == 0 else { return false }
            do {
                try openFile.truncate(atOffset: 0)
                try openFile.write(contentsOf: lateEdit)
                try openFile.close()
            } catch { preconditionFailure("Could not write through original file handle") }
            return true
        })
    let undone = try await service.restore(first.url, confirmed: first.preview, replacing: edited, undo: true)
    guard let retainedFolder = undone.retainedChanges else { preconditionFailure("An edit during rotation would be lost") }
    let retainedEdit = try Data(contentsOf: retainedFolder.appendingPathComponent("config.yaml"))
    precondition(retainedEdit == lateEdit)
    print("PASS archive undo: late write through an existing handle survives automatic backup rotation")
    let second = try await restart(undone, previous: editedSummary)
    let restored = try files(target)
    for (path, bytes) in originalFiles where !path.contains(".countdown-attachment-") {
        precondition(restored[path] == bytes, "Undo changed \(path)")
    }
    let restoredSummary = try await engine(target).estimate(profile)
    precondition(restoredSummary == full)

    // A previously confirmed archive is still valid at its old URL, but no longer owns the undo action.
    try firstBytes.write(to: first.url, options: .withoutOverwriting)
    retained[first.url.lastPathComponent] = firstBytes
    try await refuse(first, replacing: profile, expecting: second, using: engine(target))
    let reversed = try await engine(target).restore(second.url, confirmed: second.preview, replacing: profile, undo: true)
    precondition(reversed.retainedChanges == nil)
    let third = try await restart(reversed, previous: full)
    let returnedBytes = try Data(contentsOf: recordsURL)
    let returnedRecords = try await CountdownRepository(fileURL: eventsURL).loadRecords()
    precondition(returnedBytes == editedBytes && returnedRecords == [afterImport])
    // Return to the exact compact JSON fixture, including its original byte count.
    try blankRecords.write(to: recordsURL, options: .atomic)
    let emptyAgain = try await engine(target).estimate(empty)
    precondition(emptyAgain == blank.summary)

    // Replace the source after approval with a byte-for-byte copy. The swap must roll back
    // and the external replacement must survive, even though the archive still validates.
    let identical = try Data(contentsOf: third.url)
    let racing = CountdownArchive(directory: target, appVersion: "1", validate: { try checkSettings($0, $1) },
        exchange: { live, stage in
            guard renamex_np(live.path, stage.path, UInt32(RENAME_SWAP)) == 0 else { throw ArchiveFailure.unavailable }
            if FileManager.default.fileExists(atPath: live.appendingPathComponent(CountdownArchive.pendingSettings).path) {
                try identical.write(to: third.url, options: .atomic)
            }
        })
    try await refuse(third, replacing: empty, expecting: third, using: racing)
    try await refuse(third, replacing: empty, expecting: nil, using: engine(target))
    try manager.removeItem(at: third.url)
    try await refuse(third, replacing: empty, expecting: nil, using: engine(target))
    let replacement = try await engine(target).export(empty, to: third.url)
    try await refuse((third.url, replacement), replacing: empty, expecting: nil, using: engine(target))
    retained[third.url.lastPathComponent] = try Data(contentsOf: third.url)
    let reinstalled = try await engine(target).restore(first.url, confirmed: first.preview, replacing: empty)
    let fourth = try await restart(reinstalled, previous: blank.summary)
    let damaged = Data("damaged".utf8)
    try damaged.write(to: fourth.url)
    try await refuse(fourth, replacing: profile, expecting: nil, using: engine(target))
    retained[fourth.url.lastPathComponent] = damaged
    let final = try await engine(target).restore(manual, confirmed: blank, replacing: profile)
    let last = try await restart(final, previous: full)
    let fork = last.url.appendingPathComponent("..namedfork/rsrc", isDirectory: false)
    let added = Data("external edit".utf8)
    let status = added.withUnsafeBytes {
        setxattr(last.url.path, "com.apple.ResourceFork", $0.baseAddress, added.count, 0, XATTR_CREATE)
    }
    precondition(status == 0)
    try await refuse(last, replacing: empty, expecting: nil, using: engine(target))
    retained[last.url.lastPathComponent] = try Data(contentsOf: last.url)
    let again = try await engine(target).restore(first.url, confirmed: first.preview, replacing: empty)
    _ = try await restart(again, previous: blank.summary)
    let savedFork = try Data(contentsOf: fork)
    precondition(savedFork == added, "An externally edited automatic backup must survive rotation")
    print("PASS archive undo: restart, rotation, full profile, rollback, stale, missing, replaced and damaged backups")
}

private func checkResourceForks(_ root: URL, profile: ArchiveProfile, source: URL) async throws {
    let destination = root.appendingPathComponent("fork-destination")
    let manager = FileManager.default
    try manager.createDirectory(at: destination, withIntermediateDirectories: false)
    try configData.write(to: destination.appendingPathComponent("config.yaml"))
    let empty = ArchiveProfile(preferences: settingsData, events: CountdownData(), records: [], operations: [], balance: nil)
    let producer = engine(source)
    let consumer = engine(destination)
    let file = root.appendingPathComponent("Resource.countdown")
    let original = try await producer.estimate(profile)
    let zero = profile.events.items[0].attachments[1]
    let record = profile.records[0].attachments[0]
    let parts = [("Attachments", zero, Data("resource only".utf8)),
                 ("RecordAttachments", record, Data(repeating: 42, count: 590_033))]
    func attachment(_ directory: URL, _ group: String, _ item: EventAttachment) -> URL {
        directory.appendingPathComponent("\(group)/\(item.id.uuidString)/\(item.name)")
    }
    for (group, item, bytes) in parts {
        let path = attachment(source, group, item).path
        let status = bytes.withUnsafeBytes { setxattr(path, "com.apple.ResourceFork", $0.baseAddress, bytes.count, 0, XATTR_CREATE) }
        precondition(status == 0)
    }
    defer {
        for (group, item, _) in parts {
            let status = removexattr(attachment(source, group, item).path, "com.apple.ResourceFork", 0)
            precondition(status == 0)
        }
    }
    let exported = try await producer.export(profile, to: file)
    precondition(exported.summary.bytes == original.bytes + Int64(parts[0].2.count + parts[1].2.count),
                 "Resource forks must contribute their actual bytes")
    precondition(exported.summary.images == original.images && exported.summary.otherFiles == original.otherFiles)
    let bytes = try Data(contentsOf: file)
    let damaged = root.appendingPathComponent("damaged-resource.countdown")
    try rewriteArchive(bytes, at: damaged, staleDigest: "resources/events/")
    await rejected { _ = try await consumer.inspect(damaged) }
    try rewriteArchive(bytes, at: damaged, extra: "resources/records/\(zero.id.uuidString)")
    await rejected { _ = try await consumer.inspect(damaged) }
    let result = try await consumer.restore(file, confirmed: exported, replacing: empty)
    func verifyForks() throws {
        for (group, item, data) in parts {
            let url = attachment(destination, group, item)
            let contents = try Data(contentsOf: url.appendingPathComponent("..namedfork/rsrc"))
            let main = try Data(contentsOf: url)
            precondition(contents == data && main.count == item.byteCount)
        }
    }
    try verifyForks()
    let receipt = destination.appendingPathComponent(CountdownArchive.pendingSettings)
    try manager.removeItem(at: receipt)
    let previous = try await consumer.inspect(result.recovery)
    let undo = try await consumer.restore(result.recovery, confirmed: previous, replacing: profile)
    try manager.removeItem(at: receipt)
    let safety = try await consumer.inspect(undo.recovery)
    _ = try await consumer.restore(undo.recovery, confirmed: safety, replacing: empty)
    try verifyForks()
    print("PASS archive resource forks: empty and nonempty data, streaming, summary, integrity, ownership and safety restore")
}

private func checkBrokenInputs(_ file: URL, original: Data, preview: ArchivePreview,
                               consumer: CountdownArchive, empty: ArchiveProfile) async throws {
    var damagedIndex = original
    damagedIndex[original.count - 92] ^= 1
    try damagedIndex.write(to: file)
    await rejected { _ = try await consumer.inspect(file) }
    var broken = original
    broken[broken.count / 2] ^= 1
    for bytes in [broken, original.prefix(50), Data("not a zip".utf8)] {
        try bytes.write(to: file)
        await rejected { _ = try await consumer.inspect(file) }
        await rejected { _ = try await consumer.restore(file, confirmed: preview, replacing: empty) }
    }
    for name in ["../foreign", "/absolute", "manifest.json", "attachments/events/extra"] {
        try rewriteArchive(original, at: file, extra: name)
        await rejected { _ = try await consumer.inspect(file) }
    }
    for key in ["data/events.json", "attachments/events/"] {
        try rewriteArchive(original, at: file, staleDigest: key)
        await rejected { _ = try await consumer.inspect(file) }
    }
    try rewriteArchive(original, at: file, version: 2)
    do {
        _ = try await consumer.inspect(file)
        preconditionFailure("Unsupported archive version")
    } catch ArchiveFailure.incompatible {}
    try rewriteArchive(original, at: file, omitFirstFile: true)
    await rejected { _ = try await consumer.inspect(file) }
    _ = try await consumer.export(empty, to: file)
    await rejected { _ = try await consumer.restore(file, confirmed: preview, replacing: empty) }
    try original.write(to: file)
}

private func verifyRollback(target: URL, source: URL, preview: ArchivePreview, profile: ArchiveProfile) async throws {
    let config = target.appendingPathComponent("config.yaml")
    let original = try files(target)
    for lateEdit in [true, false] {
        let application = CountdownArchive(directory: target, appVersion: "1", validate: { try checkSettings($0, $1) },
            exchange: { live, stage in
                let installing = FileManager.default.fileExists(atPath: stage.appendingPathComponent(CountdownArchive.pendingSettings).path)
                if installing && lateEdit { try Data("external change".utf8).write(to: config) }
                guard renamex_np(live.path, stage.path, UInt32(RENAME_SWAP)) == 0 else { throw ArchiveFailure.unavailable }
                if installing && !lateEdit { try Data("damage".utf8).write(to: live.appendingPathComponent("money.json")) }
            })
        await rejected { _ = try await application.restore(source, confirmed: preview, replacing: profile) }
        var expected = original
        if lateEdit { expected["config.yaml"] = Data("external change".utf8) }
        let after = try files(target)
        precondition(after == expected, "Failed installation must restore the original, including last-second changes")
        try configData.write(to: config)
    }
    print("PASS archive rollback: external edit, failed post-install readback, single writer and old directory retention")
}

// Build a consistent outer ZIP and checksums so inner validation is really exercised.
private func rewriteArchive(_ original: Data, at file: URL, version: Int? = nil, extra: String? = nil,
                            omitFirstFile: Bool = false, staleDigest: String? = nil) throws {
    func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    let input = try Archive(data: original, accessMode: .read)
    let output = try Archive(accessMode: .create)
    var hashes: [String: String] = [:]
    func append(_ name: String, bytes: Data) throws {
        try output.addEntry(with: name, type: .file, uncompressedSize: Int64(bytes.count)) { offset, size in
            bytes.subdata(in: Int(offset)..<(Int(offset) + size))
        }
        hashes[name] = digest(bytes)
    }
    var skipped = false
    for entry in input where entry.path != "checksums.json" {
        if omitFirstFile && !skipped && entry.path.hasPrefix("attachments/") {
            skipped = true
            continue
        }
        var bytes = Data()
        _ = try input.extract(entry) { bytes.append($0) }
        if entry.path == "manifest.json", let version {
            var json = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] ?? [:]
            json["version"] = version
            bytes = try JSONSerialization.data(withJSONObject: json)
        }
        try append(entry.path, bytes: bytes)
    }
    if let extra { try append(extra, bytes: Data([1])) }
    if let staleDigest {
        guard let key = hashes.keys.first(where: { $0.hasPrefix(staleDigest) }) else { preconditionFailure("Missing member") }
        hashes[key] = digest(Data("stale".utf8))
    }
    try append("checksums.json", bytes: JSONEncoder().encode(hashes))
    guard var bytes = output.data else { preconditionFailure("Missing ZIP") }
    bytes[bytes.count - 2] = 64
    let seal = digest(bytes)
    bytes.append(contentsOf: seal.utf8)
    try bytes.write(to: file)
}

private func checkRecoveryFailures(under root: URL, source: URL, preview: ArchivePreview, empty: ArchiveProfile) async throws {
    let target = root.appendingPathComponent("admission")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try configData.write(to: target.appendingPathComponent("config.yaml"))
    let before = try files(target)
    let noBackup = CountdownArchive(directory: target, appVersion: "1", validate: { try checkSettings($0, $1) },
        capacity: { $0.lastPathComponent.hasSuffix(" Backups") ? 0 : Int64.max })
    do {
        _ = try await noBackup.restore(source, confirmed: preview, replacing: empty)
        preconditionFailure("The safety copy must be required")
    } catch ArchiveFailure.insufficientSpace {}
    let after = try files(target)
    precondition(after == before)
    let rollback = CountdownArchive(directory: target, appVersion: "1", validate: { try checkSettings($0, $1) },
        exchange: { live, stage in
            guard FileManager.default.fileExists(atPath: stage.appendingPathComponent(CountdownArchive.pendingSettings).path),
                  renamex_np(live.path, stage.path, UInt32(RENAME_SWAP)) == 0 else { throw ArchiveFailure.unavailable }
            try Data("fault".utf8).write(to: live.appendingPathComponent("money.json"))
        })
    do {
        _ = try await rollback.restore(source, confirmed: preview, replacing: empty)
        preconditionFailure("A failed exchange back must be explicit")
    } catch let ArchiveFailure.rollback(backup, displaced) {
        let priorFiles = try files(displaced)
        let fallback = try await rollback.inspect(backup)
        precondition(priorFiles == before && fallback.summary.events == 0 && fallback.summary.operations == 0)
    }
    let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix(".countdown-") }
    precondition(preserved.count == 1)
    let retained = try files(preserved[0])
    precondition(retained == before)
    let safety = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("admission Backups"),
                                                              includingPropertiesForKeys: nil)
    precondition(safety.count == 1)
    let valid = try await rollback.inspect(safety[0])
    precondition(valid.summary.events == 0)
    print("PASS archive fallback: missing safety space blocks replacement, failed reverse exchange retains previous tree and recovery file")
}

private func checkExpiry(in root: URL) async throws {
    let folder = root.appendingPathComponent("old")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try configData.write(to: folder.appendingPathComponent("config.yaml"))
    var stored = CountdownData()
    let past = Day(Date(timeIntervalSince1970: 0))
    stored.items = [Countdown(title: "Old", date: past, emoji: ""),
                    Countdown(title: "Retained", date: past, emoji: "", keepsAfterDate: true)]
    try JSONEncoder().encode(stored).write(to: folder.appendingPathComponent("countdowns.json"))
    let profile = ArchiveProfile(preferences: settingsData, events: stored, records: [], operations: [], balance: nil)
    let preview = try await engine(folder).export(profile, to: root.appendingPathComponent("old.countdown"))
    precondition(preview.expired == 1 && preview.summary.events == 2)
}

private func verifyPublicationRaces(directory: URL, archive: URL, empty: ArchiveProfile) async throws {
    let manager = FileManager.default
    let folder = directory.deletingLastPathComponent()
    let alias = folder.appendingPathComponent("link")
    try manager.createSymbolicLink(at: alias, withDestinationURL: directory)
    let throughLink = alias.appendingPathComponent("forbidden.countdown")
    await rejected { _ = try await engine(directory).export(empty, to: throughLink) }
    precondition(!manager.fileExists(atPath: throughLink.path))
    let bytes = try await engine(directory).estimate(empty).bytes
    let low = CountdownArchive(directory: directory, appVersion: "1", validate: { try checkSettings($0, $1) },
                               capacity: { _ in bytes })
    await rejected { _ = try await low.export(empty, to: archive) }
    let other = folder.appendingPathComponent("someone.countdown")
    for state in ["new", "existing"] {
        let external = Data(state.utf8)
        let writer = CountdownArchive(directory: directory, appVersion: "1", validate: { try checkSettings($0, $1) },
                                      capacity: { _ in
                                          try external.write(to: other, options: .atomic)
                                          return Int64.max
                                      })
        await rejected { _ = try await writer.export(empty, to: other) }
        let result = try Data(contentsOf: other)
        precondition(result == external)
    }
    let sentinel = directory.appendingPathComponent("local-only.txt")
    let before = try Data(contentsOf: sentinel)
    let late = Data("changed after preflight".utf8)
    let writer = CountdownArchive(directory: directory, appVersion: "1", validate: { try checkSettings($0, $1) },
        exchange: { live, stage in
            if FileManager.default.fileExists(atPath: stage.appendingPathComponent(CountdownArchive.pendingSettings).path) {
                try late.write(to: sentinel, options: .atomic)
            }
            guard renamex_np(live.path, stage.path, UInt32(RENAME_SWAP)) == 0 else { throw ArchiveFailure.unavailable }
        })
    let preview = try await writer.inspect(archive)
    await rejected { _ = try await writer.restore(archive, confirmed: preview, replacing: empty) }
    let actual = try Data(contentsOf: sentinel)
    precondition(actual == late)
    try before.write(to: sentinel, options: .atomic)
    print("PASS archive publication guards: ZIP overhead, new and changed destinations, symlink parent and late auxiliary edits")
}

private func verifyFinderMetadata(root: URL, source: URL, preview: ArchivePreview, empty: ArchiveProfile) async throws {
    let target = root.appendingPathComponent("finder-metadata")
    let metadata = target.appendingPathComponent("Attachments/.DS_Store")
    let file = metadata.appendingPathComponent("unrelated.txt")
    let manager = FileManager.default
    try manager.createDirectory(at: metadata, withIntermediateDirectories: true)
    try configData.write(to: target.appendingPathComponent("config.yaml"))
    try Data("preserve this".utf8).write(to: file)
    let initial = try files(target)
    let consumer = engine(target)
    await rejected { _ = try await consumer.restore(source, confirmed: preview, replacing: empty) }
    let unchanged = try files(target)
    precondition(unchanged == initial, "A folder named .DS_Store must not be silently removed")
    try manager.removeItem(at: metadata)
    try Data("Finder metadata".utf8).write(to: metadata)
    _ = try await consumer.restore(source, confirmed: preview, replacing: empty)
    let contents = try files(target)
    precondition(contents["countdowns.json"] != nil)
    print("PASS archive attachment tree: Finder metadata accepted, unrelated directory preserved")
}

// Exercise a genuine process exit. No defer, error handler or normal shutdown gets a turn.
func runArchiveInterruptionChild(_ phase: String) async throws {
    let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    guard base.lastPathComponent.hasPrefix("ArchiveChecks-"), ["before", "after"].contains(phase),
          FileManager.default.fileExists(atPath: base.appendingPathComponent(".isolated-archive-test").path) else {
        throw ArchiveFailure.unsafeLocation
    }
    let directory = base.appendingPathComponent(phase)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    try configData.write(to: directory.appendingPathComponent("config.yaml"))
    let empty = ArchiveProfile(preferences: settingsData, events: CountdownData(), records: [], operations: [], balance: nil)
    let archive = base.appendingPathComponent("Проверка.countdown")
    let worker = CountdownArchive(directory: directory, appVersion: "1", validate: { try checkSettings($0, $1) },
        exchange: { current, prepared in
            if phase == "before" { _exit(71) }
            guard renamex_np(current.path, prepared.path, UInt32(RENAME_SWAP)) == 0 else {
                throw ArchiveFailure.unavailable
            }
            _exit(72)
        })
    let preview = try await worker.inspect(archive)
    _ = try await worker.restore(archive, confirmed: preview, replacing: empty)
}

private func checkProcessInterruption(_ root: URL, profile: ArchiveProfile) async throws {
    try Data().write(to: root.appendingPathComponent(".isolated-archive-test"))
    for phase in ["before", "after"] {
        let child = Process()
        child.currentDirectoryURL = root
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--interrupt-archive", phase]
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationReason == .exit && child.terminationStatus == (phase == "before" ? 71 : 72))
        let live = root.appendingPathComponent(phase)
        let storage = CountdownRepository(fileURL: live.appendingPathComponent("countdowns.json"))
        let events = try await storage.load()
        let records = try await storage.loadRecords()
        let money = try await MoneyRepository(fileURL: live.appendingPathComponent("money.json")).loadJournal()
        let pending = live.appendingPathComponent(CountdownArchive.pendingSettings)
        if phase == "before" {
            precondition(events.items.isEmpty && records.isEmpty && money.operations.isEmpty)
            precondition(!FileManager.default.fileExists(atPath: pending.path))
        } else {
            let choices = try Data(contentsOf: pending)
            precondition(events == profile.events && records == profile.records && choices == settingsData)
            precondition(money.operations == profile.operations && money.currentBalance == profile.balance)
            for item in events.items.flatMap(\.attachments) { _ = try await storage.attachmentURL(for: item) }
            for item in records.flatMap(\.attachments) { _ = try await storage.attachmentURL(for: item, in: .records) }
        }
        let folder = root.appendingPathComponent(phase + " Backups")
        let backups = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        precondition(backups.count == 1)
        let check = try await engine(live).inspect(backups[0])
        precondition(check.summary.events == 0 && !check.summary.hasBalance)
        if phase == "after" { try FileManager.default.removeItem(at: pending) }
        let candidate = try await engine(live).undoCandidate()
        if phase == "before" {
            precondition(candidate == nil, "An interrupted preparation must not publish undo")
        } else {
            let found = candidate?.url.resolvingSymlinksInPath().path
            precondition(found == backups[0].resolvingSymlinksInPath().path && candidate?.preview == check,
                         "Undo must follow the exchanged profile")
        }
    }
    print("PASS archive interruption: abrupt process exits before and after swap preserve complete snapshots and verified safety copies")
}
