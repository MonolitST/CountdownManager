import Foundation
import CountdownCore
import CountdownManagerUI

func testApplicationConfiguration(in directory: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let shipped = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/config.yaml")
    let shippedBytes = try Data(contentsOf: shipped)
    let stock = ApplicationConfiguration.parse(shippedBytes)
    precondition(stock.issues.isEmpty, "Shipped configuration: \(stock.issues.map(\.location))")
    precondition(stock.limits.subtasksPerItem == 20 && stock.limits.attachmentsPerItem == 20 && stock.limits.linksPerItem == 20)
    precondition(stock.limits.eventNoteCharacters == 300 && ContentLimits.standard.eventNoteCharacters == 300)
    precondition(stock.limits.subtaskTextCharacters == 150 && stock.limits.recordDescriptionCharacters == 500)
    let oldNoteLimit = Data("version: 1\nlimits: {event_note_characters: 150}".utf8)
    let customNotes = directory.appendingPathComponent("old-notes")
    try manager.createDirectory(at: customNotes, withIntermediateDirectories: true)
    let oldURL = ApplicationConfiguration.file(in: customNotes)
    try oldNoteLimit.write(to: oldURL)
    let resolved = ApplicationConfiguration.load(in: customNotes, template: shipped)
    let unchanged = try Data(contentsOf: oldURL)
    precondition(resolved.limits.eventNoteCharacters == 150 && unchanged == oldNoteLimit)
    precondition(stock.timer.presetsMinutes == [3, 10, 15, 30, 40, 60, 120])
    precondition(stock.timer.defaultMinutes == 30)

    let fresh = directory.appendingPathComponent("fresh")
    let freshFile = ApplicationConfiguration.file(in: fresh)
    let freshConfiguration = ApplicationConfiguration.load(in: fresh, template: shipped)
    let seededBytes = try Data(contentsOf: freshFile)
    precondition(freshConfiguration.issues.isEmpty && seededBytes == shippedBytes, "First launch must seed the full template")

    let existing = directory.appendingPathComponent("existing")
    let file = ApplicationConfiguration.file(in: existing)
    try manager.createDirectory(at: existing, withIntermediateDirectories: true)
    let custom = Data("""
        # My personal configuration
        version: 1
        limits:
          subtasks_per_item: 6 # Keep my smaller limit
        timer:
          presets_minutes: [11, 2]
          default_minutes: 2
        """.utf8)
    try custom.write(to: file)
    let originalModification = Date(timeIntervalSince1970: 1_000_000)
    try manager.setAttributes([.modificationDate: originalModification], ofItemAtPath: file.path)
    let firstLaunch = ApplicationConfiguration.load(in: existing, template: shipped)
    let newerTemplate = directory.appendingPathComponent("new-template.yaml")
    try Data("version: 1\nlimits: {subtasks_per_item: 18, links_per_item: 25}\n".utf8).write(to: newerTemplate)
    let afterUpdate = ApplicationConfiguration.load(in: existing, template: newerTemplate)
    let updatedBytes = try Data(contentsOf: file)
    precondition(updatedBytes == custom, "An application update must preserve every byte of personal configuration")
    let modification = try manager.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
    precondition(modification == originalModification, "An update must not rewrite an existing file")
    precondition(firstLaunch.issues.isEmpty && afterUpdate.issues.isEmpty)
    precondition(firstLaunch.limits.subtasksPerItem == 6 && firstLaunch.limits.linksPerItem == 20)
    precondition(afterUpdate.limits.subtasksPerItem == 6 && afterUpdate.limits.linksPerItem == 25)
    precondition(afterUpdate.timer.presetsMinutes == [11, 2] && afterUpdate.timer.defaultMinutes == 2)

    try testConfigurationFailures(file: file, template: shipped)
    try testConfigurationProfileIsolation(in: directory)
}

private func testConfigurationProfileIsolation(in directory: URL) throws {
    let manager = FileManager.default
    let production = directory.appendingPathComponent("symbolic-target")
    try manager.createDirectory(at: production, withIntermediateDirectories: true)
    let home = directory.appendingPathComponent("isolated")
    let support = home.appendingPathComponent("Application Support")
    try manager.createDirectory(at: support, withIntermediateDirectories: true)
    try validateIsolatedSupport(home: home, production: production)
    try manager.createSymbolicLink(at: support.appendingPathComponent("CountdownManager"), withDestinationURL: production)
    do {
        try validateIsolatedSupport(home: home, production: production)
        preconditionFailure("A redirected support directory would reach outside the isolated profile")
    } catch let error as CocoaError {
        precondition(error.code == .fileReadNoPermission)
    }
    precondition(!manager.fileExists(atPath: ApplicationConfiguration.file(in: production).path))
}

private func testConfigurationFailures(file: URL, template: URL) throws {
    let directory = file.deletingLastPathComponent()
    let malformed = Data("limits: [\n".utf8)
    try malformed.write(to: file)
    let fallback = ApplicationConfiguration.load(in: directory, template: template)
    let malformedBytes = try Data(contentsOf: file)
    precondition(malformedBytes == malformed, "Invalid YAML is still the user's file")
    precondition(fallback.limits == .standard && !fallback.issues.isEmpty)

    let partial = ApplicationConfiguration.parse(Data("""
        version: 1
        limits:
          subtasks_per_item: 7
        timer:
          presets_minutes: [5, 5]
        """.utf8))
    precondition(partial.limits.subtasksPerItem == 7)
    precondition(partial.timer.presetsMinutes == [3, 10, 15, 30, 40, 60, 120])
    precondition(partial.issues.map(\.location) == ["timer.presets_minutes"])
    let nullPreset = ApplicationConfiguration.parse(Data("timer: {default_minutes: null}".utf8))
    precondition(nullPreset.issues.map(\.location) == ["timer.default_minutes"])

    let unsupported = ApplicationConfiguration.parse(Data("version: 999\nlimits: {subtasks_per_item: 6}".utf8))
    precondition(unsupported.limits == .standard && unsupported.issues.map(\.location) == ["version"])
    let typo = ApplicationConfiguration.parse(Data("limits: {subtaks_per_item: 6}".utf8))
    precondition(typo.issues.map(\.location) == ["limits.subtaks_per_item"])
    let duplicate = ApplicationConfiguration.parse(Data("version: 1\nversion: 1\n".utf8))
    precondition(!duplicate.issues.isEmpty, "Duplicate YAML keys must be reported")

    let invalidSpendingTilePaint = ApplicationConfiguration.parse(Data("""
        limits: {subtasks_per_item: 6}
        palette:
          components:
            money:
              spending_tiles:
                terracotta: "#abc"
        """.utf8))
    precondition(invalidSpendingTilePaint.issues.map(\.location) == ["components.money.spending_tiles.terracotta"])
    precondition(invalidSpendingTilePaint.limits.subtasksPerItem == 6)
}
