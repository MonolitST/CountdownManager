import CountdownCore
import Foundation

/// Only portable app choices cross the archive boundary. Never import a defaults domain.
package struct ArchivePreferences: Codable, Equatable, Sendable {
    let language: String
    let appearance: String
    let weatherEnabled: Bool
    let location: String
    let keepAwake: Bool
    let eventLists: [String: Bool]
    let recordLists: [String: Bool]

    package init(_ defaults: UserDefaults) {
        language = (AppLanguage.selection(in: defaults) ?? .english).rawValue
        let theme = defaults.string(forKey: "appearance.selection") ?? ""
        appearance = (ApplicationAppearanceSelection(rawValue: theme) ?? .system).rawValue
        weatherEnabled = defaults.bool(forKey: "weather.enabled")
        location = WeatherLocationSelection(storedValue: defaults.string(forKey: "weather.location")).storedValue
        keepAwake = defaults.bool(forKey: "keepAwake.enabled")
        eventLists = defaults.dictionary(forKey: "expandedSubtasksByEvent") as? [String: Bool] ?? [:]
        recordLists = defaults.dictionary(forKey: "expandedSubtasksByRecord") as? [String: Bool] ?? [:]
    }

    package static func validated(_ data: Data) throws -> Self {
        let settings = try JSONDecoder().decode(Self.self, from: data)
        guard AppLanguage(rawValue: settings.language) != nil,
              ApplicationAppearanceSelection(rawValue: settings.appearance) != nil,
              WeatherLocationSelection(storedValue: settings.location).storedValue == settings.location,
              settings.eventLists.keys.allSatisfy({ UUID(uuidString: $0) != nil }),
              settings.recordLists.keys.allSatisfy({ UUID(uuidString: $0) != nil }) else {
            throw ArchiveFailure.invalid
        }
        return settings
    }

    package static func validate(_ preferences: Data, configuration: Data) throws {
        _ = try validated(preferences)
        guard !configuration.isEmpty, ApplicationConfiguration.parse(configuration).issues.isEmpty else {
            throw ArchiveFailure.invalid
        }
    }

    // The receipt is installed with the profile. Applying it is idempotent if the process
    // is interrupted after the directory exchange or during the first subsequent launch.
    package static func consumePending(in directory: URL, defaults: UserDefaults) throws {
        let receipt = directory.appendingPathComponent(CountdownArchive.pendingSettings)
        guard FileManager.default.fileExists(atPath: receipt.path) else { return }
        let attributes = try FileManager.default.attributesOfItem(atPath: receipt.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.int64Value <= 64 * 1024 * 1024 else {
            throw ArchiveFailure.invalid
        }
        let choices = try validated(Data(contentsOf: receipt))
        AppLanguage(rawValue: choices.language)?.save(to: defaults)
        defaults.set(choices.appearance, forKey: "appearance.selection")
        defaults.set(choices.weatherEnabled, forKey: "weather.enabled")
        defaults.set(choices.location, forKey: "weather.location")
        defaults.set(choices.keepAwake, forKey: "keepAwake.enabled")
        defaults.set(choices.eventLists, forKey: "expandedSubtasksByEvent")
        defaults.set(choices.recordLists, forKey: "expandedSubtasksByRecord")
        guard defaults.synchronize(), ArchivePreferences(defaults) == choices else { throw ArchiveFailure.unavailable }
        try FileManager.default.removeItem(at: receipt)
    }
}
