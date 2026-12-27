import Foundation
import CountdownCore
import CountdownManagerUI

@MainActor
func testArchiveWorkflow(in root: URL) async throws {
    let source = root.appendingPathComponent("source")
    let target = root.appendingPathComponent("other")
    let config = ApplicationConfiguration.file(in: source)
    let targetConfig = ApplicationConfiguration.file(in: target)
    let manager = FileManager.default
    try manager.createDirectory(at: source, withIntermediateDirectories: true)
    try manager.createDirectory(at: target, withIntermediateDirectories: true)
    let sourceName = "ArchiveChecks.source." + UUID().uuidString
    let targetName = "ArchiveChecks.target." + UUID().uuidString
    let sourceDefaults = UserDefaults(suiteName: sourceName)!
    let targetDefaults = UserDefaults(suiteName: targetName)!
    defer {
        sourceDefaults.removePersistentDomain(forName: sourceName)
        targetDefaults.removePersistentDomain(forName: targetName)
    }
    let saved = Data("version: 1\nlimits: {event_note_characters: 350}\n".utf8)
    let previous = Data("version: 1\nlimits: {event_note_characters: 120}\n".utf8)
    try saved.write(to: config)
    try previous.write(to: targetConfig)
    let id = UUID()
    sourceDefaults.set("ru", forKey: "app.language")
    sourceDefaults.set("dark", forKey: "appearance.selection")
    sourceDefaults.set("moscow", forKey: "weather.location")
    sourceDefaults.set(true, forKey: "weather.enabled")
    sourceDefaults.set(true, forKey: "keepAwake.enabled")
    sourceDefaults.set([id.uuidString: false], forKey: "expandedSubtasksByEvent")
    let recordID = UUID()
    sourceDefaults.set([recordID.uuidString: false], forKey: "expandedSubtasksByRecord")
    sourceDefaults.set("private", forKey: "other")
    targetDefaults.set("en", forKey: "app.language")
    targetDefaults.set(1234.5, forKey: "timer.deadline")
    targetDefaults.set(true, forKey: "SUEnableAutomaticChecks")
    let choices = ArchivePreferences(sourceDefaults)
    let settings = try JSONEncoder().encode(choices)
    precondition(!String(decoding: settings, as: UTF8.self).contains("private"))
    try ArchivePreferences.validate(settings, configuration: saved)
    do {
        try ArchivePreferences.validate(settings, configuration: Data("limits: [".utf8))
        preconditionFailure("Invalid YAML must not be used for restore")
    } catch ArchiveFailure.invalid {}
    let store = Store(fileURL: source.appendingPathComponent("countdowns.json"), disclosureDefaults: sourceDefaults,
                      loginItemManagementIsAvailable: false)
    for _ in 0..<200 where store.isLoading || store.isLoadingRecords || store.money.isLoading {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    let emptySession = EventEditorSession()
    precondition(store.beginArchive(editors: emptySession))
    precondition(store.showsEmptyEventList && store.showsEmptyRecordList && !store.eventCreationIsAvailable)
    store.endArchive(editors: emptySession)
    let event = Countdown(id: id, title: "Trip", note: String(repeating: "🙂", count: 300),
                          date: Day(Date()), emoji: "", subtasks: [try Subtask(text: "One")])
    let completed = await store.save(event, primary: true)
    precondition(completed)
    let editors = EventEditorSession()
    precondition(editors.beginDesktopEditor())
    precondition(!store.beginArchive(editors: editors) && editors.desktopIsPresented)
    editors.endDesktopEditor()
    precondition(editors.beginPanelEditor())
    precondition(!store.beginArchive(editors: editors) && editors.isPresented)
    editors.endPanelEditor()
    precondition(editors.beginSubtaskTransfer(eventID: id, subtaskID: event.subtasks[0].id, surface: .desktop, date: event.date))
    let activeDraft = editors.subtaskTransfer
    precondition(!store.beginArchive(editors: editors) && editors.subtaskTransfer == activeDraft)
    editors.endSubtaskTransfer()
    let noDraft = UUID()
    let draft = await store.beginAttachmentDraft(noDraft)
    precondition(draft && !store.beginArchive(editors: editors))
    await store.discardAttachmentDraft(noDraft)
    precondition(store.beginArchive(editors: editors) && !store.beginArchive(editors: editors) && store.hasPendingPersistence && !store.money.canMutate)
    precondition(!editors.beginPanelEditor() && !editors.beginDesktopEditor())
    precondition(!editors.beginSubtaskTransfer(eventID: id, subtaskID: event.subtasks[0].id, surface: .panel, date: event.date))
    precondition(store.eventsAreReadable && store.recordsAreReadable && !store.showsEmptyEventList)
    precondition(store.showsEmptyRecordList && !store.active.contains(where: { $0.title == "missing" }))
    let refused = await store.save(Countdown(title: "Late", date: Day(Date()), emoji: ""), primary: false)
    precondition(!refused && !store.eventCreationIsAvailable && !store.recordCreationIsAvailable)
    let file = root.appendingPathComponent("Roundtrip.countdown")
    func archive(_ folder: URL) -> CountdownArchive {
        CountdownArchive(directory: folder, appVersion: "1.45.0", validate: { try ArchivePreferences.validate($0, configuration: $1) })
    }
    let exported = try await archive(source).export(store.archiveProfile(preferences: settings), to: file)
    store.endArchive(editors: editors)
    precondition(editors.beginPanelEditor())
    editors.endPanelEditor()
    precondition(!store.hasPendingPersistence && store.money.canMutate)
    let other = archive(target)
    let checked = try await other.inspect(file)
    precondition(exported == checked && checked.summary.events == 1)
    let oldChoices = ArchivePreferences(targetDefaults)
    let old = ArchiveProfile(preferences: try JSONEncoder().encode(oldChoices), events: CountdownData(),
                             records: [], operations: [], balance: nil)
    let result = try await other.restore(file, confirmed: checked, replacing: old)
    let receipt = target.appendingPathComponent(CountdownArchive.pendingSettings)
    let pending = try Data(contentsOf: receipt)
    precondition(pending == settings && ArchivePreferences(targetDefaults) == oldChoices)
    try ArchivePreferences.consumePending(in: target, defaults: targetDefaults)
    precondition(ArchivePreferences(targetDefaults) == choices)
    precondition(targetDefaults.string(forKey: "app.language") == "ru")
    precondition(targetDefaults.string(forKey: "appearance.selection") == "dark")
    precondition(targetDefaults.bool(forKey: "weather.enabled") && targetDefaults.string(forKey: "weather.location") == "moscow")
    precondition(targetDefaults.bool(forKey: "keepAwake.enabled"))
    precondition(!SubtaskDisclosurePersistence(defaults: targetDefaults).isExpanded(eventID: id))
    precondition(!SubtaskDisclosurePersistence(defaults: targetDefaults, key: "expandedSubtasksByRecord")
        .isExpanded(eventID: recordID))
    try pending.write(to: receipt)
    try ArchivePreferences.consumePending(in: target, defaults: targetDefaults)
    precondition(!manager.fileExists(atPath: receipt.path))
    precondition(targetDefaults.double(forKey: "timer.deadline") == 1234.5 && targetDefaults.bool(forKey: "SUEnableAutomaticChecks"))
    precondition(targetDefaults.string(forKey: "other") == nil && ArchivePreferences(targetDefaults) == choices)
    let restored = try await CountdownRepository(fileURL: target.appendingPathComponent("countdowns.json")).load()
    let yaml = try Data(contentsOf: targetConfig)
    precondition(restored == store.data && yaml == saved)
    let safety = try await other.inspect(result.recovery)
    let current = ArchiveProfile(preferences: settings, events: restored, records: [], operations: [], balance: nil)
    _ = try await other.restore(result.recovery, confirmed: safety, replacing: current)
    try ArchivePreferences.consumePending(in: target, defaults: targetDefaults)
    let rolledBack = try Data(contentsOf: targetConfig)
    precondition(rolledBack == previous && ArchivePreferences(targetDefaults) == oldChoices)
    precondition(targetDefaults.string(forKey: "app.language") == "en")
    precondition(targetDefaults.string(forKey: "appearance.selection") == "system")
    precondition(!targetDefaults.bool(forKey: "weather.enabled") && targetDefaults.string(forKey: "weather.location") == "automatic")
    precondition(!targetDefaults.bool(forKey: "keepAwake.enabled"))
    try await testDeferredExpiryDuringArchive(in: root.appendingPathComponent("midnight"), defaults: sourceDefaults)
    print("PASS archive workflow: busy gates, portable settings, untouched local timer and updater, launch replay, recovery and configuration")
}

@MainActor
private func testDeferredExpiryDuringArchive(in directory: URL, defaults: UserDefaults) async throws {
    let file = directory.appendingPathComponent("countdowns.json")
    var time = Date()
    let store = Store(fileURL: file, disclosureDefaults: defaults, now: { time }, loginItemManagementIsAvailable: false)
    for _ in 0..<200 where store.isLoading || store.isLoadingRecords || store.money.isLoading {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    let event = Countdown(title: "One day", date: Day(time), emoji: "")
    let saved = await store.save(event, primary: true)
    let before = try Data(contentsOf: file)
    precondition(saved && store.beginMaterialResolution())
    time = Calendar.current.date(byAdding: .day, value: 1, to: time)!
    store.refresh()
    store.endMaterialResolution()
    let session = EventEditorSession()
    precondition(store.beginArchive(editors: session))
    await Task.yield()
    let during = try Data(contentsOf: file)
    precondition(store.data.items == [event] && during == before)
    store.endArchive(editors: session)
    for _ in 0..<200 where store.hasPendingPersistence { try await Task.sleep(nanoseconds: 10_000_000) }
    let after = try await CountdownRepository(fileURL: file).load()
    precondition(!store.hasPendingPersistence && after.items.isEmpty && after.primaryID == nil)
    print("PASS deferred archive normalization: no expiry write during archive, persisted after release")
}
