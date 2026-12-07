import Foundation
import CountdownCore
import Yams

package enum ConfigurationValue: Decodable, Equatable, Sendable {
    case mapping([String: ConfigurationValue])
    case sequence([ConfigurationValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    package init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let mapping = try? value.decode([String: ConfigurationValue].self) { self = .mapping(mapping) }
        else if let sequence = try? value.decode([ConfigurationValue].self) { self = .sequence(sequence) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
        else { self = .string(try value.decode(String.self)) }
    }

    var mapping: [String: ConfigurationValue]? {
        if case let .mapping(value) = self { return value }
        return nil
    }

    var string: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    var number: Double? {
        if case let .number(value) = self { return value }
        return nil
    }
}

package struct ConfigurationIssue: Equatable {
    package let location: String

    var description: String { AppText.string("settings.configuration.issue", location) }

    fileprivate init(_ location: String) { self.location = location }
}

package struct ApplicationConfiguration {
    package let limits: ContentLimits
    package let timer: TimerConfiguration
    let palette: ApplicationPalette
    package let issues: [ConfigurationIssue]

    private static let maximumBytes = 256 * 1024
    private static let filename = "config.yaml"
    fileprivate static let standard = ApplicationConfiguration(
        limits: .standard, timer: .standard, palette: .standard, issues: []
    )

    static var productionDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CountdownManager", isDirectory: true)
    }

    package static func file(in directory: URL) -> URL {
        directory.appendingPathComponent(filename)
    }

    package static func load(in directory: URL, template: URL?) -> Self {
        let file = file(in: directory)
        let defaults = template.map(readDefaults) ?? ConfigurationDefaults()
        do {
            return try read(file, defaults: defaults)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            guard let template else { return .standard }
            do {
                try seed(template: template, at: file)
                return try read(file, defaults: defaults)
            } catch {
                return defaults.configuration.fallback(at: filename)
            }
        } catch {
            return defaults.configuration.fallback(at: filename)
        }
    }

    package static func parse(_ data: Data) -> Self {
        parse(data, defaults: ConfigurationDefaults())
    }

    private static func parse(_ data: Data, defaults: ConfigurationDefaults) -> Self {
        guard data.count <= maximumBytes else { return defaults.configuration.fallback(at: filename) }
        do {
            let document = try YAMLDecoder().decode(
                ConfigurationDocument.self, from: data, userInfo: [.configurationDefaults: defaults]
            )
            return document.configuration
        } catch {
            return defaults.configuration.fallback(at: location(of: error, default: filename))
        }
    }

    fileprivate static func location(of error: Error, default fallback: String) -> String {
        if let error = error as? InvalidPalette { return error.path }
        let context: DecodingError.Context
        switch error {
        case let DecodingError.typeMismatch(_, details), let DecodingError.valueNotFound(_, details),
             let DecodingError.dataCorrupted(details):
            context = details
        case let DecodingError.keyNotFound(key, details):
            return (details.codingPath + [key]).map(\.stringValue).joined(separator: ".")
        default:
            return fallback
        }
        if let parsingError = context.underlyingError as? YamlError {
            switch parsingError {
            case let .scanner(_, _, mark, _), let .parser(_, _, mark, _), let .composer(_, _, mark, _):
                return "\(fallback):\(mark.line):\(mark.column)"
            default: break
            }
        }
        return context.codingPath.isEmpty ? fallback : context.codingPath.map(\.stringValue).joined(separator: ".")
    }

    fileprivate func fallback(at location: String) -> Self {
        Self(limits: limits, timer: timer, palette: palette, issues: [ConfigurationIssue(location)])
    }

    private static func readDefaults(_ template: URL) -> ConfigurationDefaults {
        guard let data = try? Data(contentsOf: template),
              let bundled = try? YAMLDecoder().decode(BundledPalette.self, from: data) else {
            return ConfigurationDefaults()
        }
        let configuration = parse(data)
        return configuration.issues.isEmpty
            ? ConfigurationDefaults(configuration: configuration, palette: bundled.palette)
            : ConfigurationDefaults()
    }

    private static func read(_ file: URL, defaults: ConfigurationDefaults) throws -> Self {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            return defaults.configuration.fallback(at: filename)
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return parse(try handle.read(upToCount: maximumBytes + 1) ?? Data(), defaults: defaults)
    }

    private static func seed(template: URL, at destination: URL) throws {
        let manager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".config-\(UUID().uuidString).yaml")
        try manager.copyItem(at: template, to: temporary)
        defer { try? manager.removeItem(at: temporary) }
        do {
            // Publish a complete file only if no other launch or editor has created it.
            try manager.linkItem(at: temporary, to: destination)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            return
        }
    }

    private struct BundledPalette: Decodable {
        var palette: [String: ConfigurationValue] = [:]

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            palette = try fields.decodeIfPresent([String: ConfigurationValue].self, forKey: .palette) ?? [:]
        }

        private enum CodingKeys: CodingKey { case palette }
    }
}

private struct ConfigurationDefaults {
    var configuration: ApplicationConfiguration = .standard
    var palette: [String: ConfigurationValue] = [:]

    func applyingPalette(_ userPalette: [String: ConfigurationValue]) throws -> ApplicationPalette {
        try ApplicationPalette.resolve(userPalette, defaults: palette)
    }
}

package func validateIsolatedSupport(home: URL, production: URL) throws {
    let home = home.standardizedFileURL.resolvingSymlinksInPath()
    let production = production.standardizedFileURL.resolvingSymlinksInPath()
    guard home.path != production.path, !home.path.hasPrefix(production.path + "/"),
          !production.path.hasPrefix(home.path + "/") else {
        throw CocoaError(.fileReadNoPermission)
    }

    let supportParent = home.appendingPathComponent("Application Support", isDirectory: true)
    let support = supportParent.appendingPathComponent("CountdownManager", isDirectory: true)
    for directory in [supportParent, support] {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
            // A symlink could point into an ordinary profile. A missing child is safe to create.
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileReadNoPermission)
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return
        }
    }
}

private extension CodingUserInfoKey {
    static let configurationDefaults = CodingUserInfoKey(rawValue: "countdown.configuration.defaults")!
}

private struct ConfigurationDocument: Decodable {
    let configuration: ApplicationConfiguration

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        let defaults = decoder.userInfo[.configurationDefaults] as? ConfigurationDefaults ?? ConfigurationDefaults()
        let versionKey = Key("version")
        let version = try fields.contains(versionKey) ? fields.decode(Int.self, forKey: versionKey) : 1
        guard version == 1 else {
            configuration = defaults.configuration.fallback(at: "version")
            return
        }
        var issues = fields.allKeys
            .map(\.stringValue)
            .filter { !["version", "limits", "timer", "palette"].contains($0) }
            .sorted().map(ConfigurationIssue.init)
        func read<T>(_ section: String, keys: Set<String>? = nil, fallback: T, decode: (Decoder) throws -> T) -> T {
            let key = Key(section)
            guard fields.contains(key) else { return fallback }
            do {
                let sectionDecoder = try fields.superDecoder(forKey: key)
                if let keys {
                    let fieldKeys = try sectionDecoder.container(keyedBy: Key.self).allKeys.map(\.stringValue)
                    issues.append(contentsOf: fieldKeys.filter { !keys.contains($0) }.sorted().map {
                        ConfigurationIssue("\(section).\($0)")
                    })
                }
                return try decode(sectionDecoder)
            } catch {
                issues.append(ConfigurationIssue(ApplicationConfiguration.location(of: error, default: section)))
                return fallback
            }
        }

        let limits = read("limits", keys: [
            "subtask_text_characters", "event_note_characters", "record_description_characters",
            "money_operation_note_characters", "subtasks_per_item", "attachments_per_item", "links_per_item"
        ], fallback: defaults.configuration.limits) { decoder in
            try ContentLimits(from: decoder, defaults: defaults.configuration.limits)
        }
        let timer = read("timer", keys: ["presets_minutes", "default_minutes", "completion_alert_seconds"],
                         fallback: defaults.configuration.timer) { decoder in
            try TimerConfiguration(from: decoder, defaults: defaults.configuration.timer)
        }
        let palette = read("palette", fallback: defaults.configuration.palette) { decoder in
            let values = try [String: ConfigurationValue](from: decoder)
            return try defaults.applyingPalette(values)
        }
        configuration = ApplicationConfiguration(limits: limits, timer: timer, palette: palette, issues: issues)
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(_ value: String) { stringValue = value }
        init(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) { return nil }
    }
}
