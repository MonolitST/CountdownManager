import AppKit
import SwiftUI

/// Resolved once at launch. The two window hierarchies can share a profile without sharing overrides.
package struct ApplicationPalette: Sendable {
    package let mini: WindowPalette
    package let desktop: WindowPalette

    package static let standard = Self(mini: .standard, desktop: .standard)

    package static func resolve(
        _ values: [String: ConfigurationValue], defaults: [String: ConfigurationValue] = [:]
    ) throws -> Self {
        let builtIn = try PaletteInput.read(defaults, path: "palette", shared: true)
        let shared = try PaletteInput.read(values, path: "palette", shared: true)
        func window(_ name: String) throws -> WindowPalette {
            let defaultWindow = try PaletteInput.readWindow(name, in: defaults)
            let userWindow = try PaletteInput.readWindow(name, in: values)
            return try WindowPalette(input: builtIn.overlay(defaultWindow).overlay(shared).overlay(userWindow))
        }
        // Validate the shared layer even when both windows replace an invalid value.
        _ = try WindowPalette(input: builtIn.overlay(shared))
        return try Self(mini: window("mini"), desktop: window("desktop"))
    }
}

package enum PaletteAppearance: String, CaseIterable, Sendable {
    case light, dark
    case lightContrast = "light_high_contrast"
    case darkContrast = "dark_high_contrast"

    fileprivate init(_ scheme: ColorScheme, highContrast: Bool) {
        self = scheme == .dark ? (highContrast ? .darkContrast : .dark) : (highContrast ? .lightContrast : .light)
    }

    fileprivate var base: Self { scheme == .dark ? .dark : .light }
    var scheme: ColorScheme { self == .dark || self == .darkContrast ? .dark : .light }
    var highContrast: Bool { self == .lightContrast || self == .darkContrast }

    func drawing<T>(in effectiveAppearance: NSAppearance?, _ resolve: () -> T) -> T {
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        let matching = effectiveAppearance.flatMap { target in
            target.bestMatch(from: [.aqua, .darkAqua]) == name ? target : nil
        } ?? NSAppearance(named: name)
        guard let matching else { return resolve() }
        var value: T?
        matching.performAsCurrentDrawingAppearance { value = resolve() }
        return value ?? resolve()
    }
}

package enum MoneySpendingTileTone: String, CaseIterable, Sendable {
    case clay, terracotta, brick
    case sage = "income_sage"
    case fern = "income_fern"
    case pine = "income_pine"

    fileprivate var paintKey: String { "money.spending_tiles." + rawValue }

    fileprivate func standard(_ appearance: PaletteAppearance) -> Color {
        let rgb: UInt32
        switch (self, appearance) {
        case (.clay, .light): rgb = 0xEDC29C
        case (.terracotta, .light): rgb = 0xE8A082
        case (.brick, .light): rgb = 0xD58B7D
        case (.clay, .dark): rgb = 0x8B5739
        case (.terracotta, .dark): rgb = 0xA14E3D
        case (.brick, .dark): rgb = 0x77382F
        case (.clay, .lightContrast): rgb = 0xF5D5B5
        case (.terracotta, .lightContrast): rgb = 0xF1B6A0
        case (.brick, .lightContrast): rgb = 0xE4A396
        case (.clay, .darkContrast): rgb = 0x78472D
        case (.terracotta, .darkContrast): rgb = 0x84392E
        case (.brick, .darkContrast): rgb = 0x65271F
        case (.sage, .light): rgb = 0xAFD3AF
        case (.fern, .light): rgb = 0x99C6A7
        case (.pine, .light): rgb = 0x87B899
        case (.sage, .dark): rgb = 0x3D674B
        case (.fern, .dark): rgb = 0x345C50
        case (.pine, .dark): rgb = 0x2C5641
        case (.sage, .lightContrast): rgb = 0xC9E5BF
        case (.fern, .lightContrast): rgb = 0xB6DEC5
        case (.pine, .lightContrast): rgb = 0xA7D5B9
        case (.sage, .darkContrast): rgb = 0x31583D
        case (.fern, .darkContrast): rgb = 0x294E42
        case (.pine, .darkContrast): rgb = 0x224534
        }
        return spendingTileColor(rgb)
    }
}

private func spendingTileColor(_ rgb: UInt32) -> Color {
    Color(red: Double((rgb >> 16) & 0xff) / 255,
          green: Double((rgb >> 8) & 0xff) / 255,
          blue: Double(rgb & 0xff) / 255)
}

private enum PaletteRole: String, CaseIterable, Sendable {
    case canvas = "window_background"
    case surface = "card_background"
    case elevated = "selected_card_background"
    case ink = "text"
    case secondaryInk = "secondary_text"
    case border
    case accent
    case accentInk = "accent_text"
    case onAccent = "text_on_accent"
    case today
    case completed = "completed_subtask"
    case warning
    case validation = "validation_error"
    case destructive
    case timerSurface = "timer_running_background"
    case timerFinished = "timer_finished"
    case moneyIncome = "money_income"
    case selectedSegment = "selected_segment_tint"
    case nativePrimary = "native_primary_text"
    case nativeSecondary = "native_secondary_text"

    func standard(_ appearance: PaletteAppearance) -> Color {
        let scheme = appearance.scheme
        let contrast = appearance.highContrast
        switch self {
        case .canvas: return AuroraInstrument.canvas(for: scheme)
        case .surface: return AuroraInstrument.surface(for: scheme, elevated: false, highContrast: contrast)
        case .elevated: return AuroraInstrument.surface(for: scheme, elevated: true, highContrast: contrast)
        case .ink: return AuroraInstrument.ink(for: scheme)
        case .secondaryInk: return AuroraInstrument.secondaryInk(for: scheme)
        case .border: return AuroraInstrument.stroke(for: scheme, highContrast: contrast)
        case .accent: return AuroraInstrument.accent(for: scheme, highContrast: contrast)
        case .accentInk: return AuroraInstrument.accentInk(for: scheme, highContrast: contrast)
        case .onAccent: return scheme == .dark ? AuroraInstrument.canvas(for: scheme) : .white
        case .today: return AuroraInstrument.todayColor(for: scheme, highContrast: contrast)
        case .completed: return AuroraInstrument.completedCheck(for: scheme, highContrast: contrast)
        case .warning: return AuroraInstrument.warningInk(for: scheme, highContrast: contrast)
        case .validation: return .red
        case .destructive: return Color(nsColor: .systemRed)
        case .timerSurface: return AuroraInstrument.timerSurface(for: scheme)
        case .timerFinished: return AuroraInstrument.finishedColor(for: scheme, highContrast: contrast)
        case .moneyIncome: return MoneyOperationPresentation.incomeInk(for: scheme, highContrast: contrast)
        case .selectedSegment: return AuroraInstrument.accentInk(for: .light, highContrast: scheme == .light || contrast)
        case .nativePrimary: return .primary
        case .nativeSecondary: return .secondary
        }
    }
}

private enum PaletteSystemColor: String, Sendable {
    case swiftuiRed = "swiftui_red"
    case appkitRed = "appkit_red"
    case primary, secondary, text
    case textBackground = "text_background"
    case placeholderText = "placeholder_text"
    case label, orange, underPageBackground = "under_page_background"

    var swiftUI: Color {
        switch self {
        case .swiftuiRed: return .red
        case .primary: return .primary
        case .secondary: return .secondary
        default: return Color(nsColor: native)
        }
    }

    var native: NSColor {
        switch self {
        case .swiftuiRed: return NSColor(Color.red)
        case .appkitRed: return .systemRed
        case .primary, .label: return .labelColor
        case .secondary: return .secondaryLabelColor
        case .text: return .textColor
        case .textBackground: return .textBackgroundColor
        case .placeholderText: return .placeholderTextColor
        case .orange: return .systemOrange
        case .underPageBackground: return .underPageBackgroundColor
        }
    }
}

private indirect enum PalettePaint: Sendable {
    case rgba(Double, Double, Double, Double)
    case system(PaletteSystemColor)
    case standard(PaletteRole)
    case opacity(Self, Double)

    func color(_ appearance: PaletteAppearance) -> Color {
        switch self {
        case let .rgba(red, green, blue, alpha): return Color(red: red, green: green, blue: blue, opacity: alpha)
        case let .system(value): return value.swiftUI
        case let .standard(role): return role.standard(appearance)
        case let .opacity(paint, alpha): return paint.color(appearance).opacity(alpha)
        }
    }

    func native(_ appearance: PaletteAppearance) -> NSColor {
        switch self {
        case let .system(value): return value.native
        case let .opacity(paint, alpha):
            let color = paint.native(appearance)
            return color.withAlphaComponent(color.alphaComponent * alpha)
        default: return NSColor(color(appearance))
        }
    }
}

struct InvalidPalette: LocalizedError {
    let path: String
    let reason: String

    var errorDescription: String? { "\(path): \(reason)" }
}

private struct PaletteInput {
    let colors: [String: ConfigurationValue]
    let components: [String: ConfigurationValue]

    static func read(_ object: [String: ConfigurationValue], path: String, shared: Bool = false) throws -> Self {
        let keys: Set<String> = shared ? ["colors", "components", "mini", "desktop"] : ["colors", "components"]
        try checkKeys(object, keys, at: path)
        let colors = try mapping(object["colors"], at: "\(path).colors")
        try checkKeys(colors, Set(PaletteRole.allCases.map(\.rawValue)), at: "\(path).colors")
        let components = try mapping(object["components"], at: "\(path).components")
        return try Self(colors: colors, components: flatten(components, prefix: "", path: "\(path).components"))
    }

    static func readWindow(_ name: String, in object: [String: ConfigurationValue]) throws -> Self {
        let path = "palette.\(name)"
        return try read(mapping(object[name], at: path), path: path)
    }

    static func checkKeys(_ values: [String: ConfigurationValue], _ expected: Set<String>, at path: String) throws {
        if let unknown = values.keys.sorted().first(where: { !expected.contains($0) }) {
            throw InvalidPalette(path: "\(path).\(unknown)", reason: "unknown key")
        }
    }

    static func mapping(_ value: ConfigurationValue?, at path: String) throws -> [String: ConfigurationValue] {
        guard let value else { return [:] }
        guard case let .mapping(result) = value else {
            throw InvalidPalette(path: path, reason: "expected a mapping")
        }
        return result
    }

    private static func flatten(
        _ entries: [String: ConfigurationValue], prefix: String, path: String
    ) throws -> [String: ConfigurationValue] {
        var result: [String: ConfigurationValue] = [:]
        for (key, value) in entries.sorted(by: { $0.key < $1.key }) {
            guard !key.contains(".") else {
                throw InvalidPalette(path: "\(path).\(key)", reason: "use nested component keys")
            }
            let name = prefix + key
            if PaletteComponents.paints.contains(name) || PaletteComponents.opacities.contains(name) {
                result[name] = value
            } else if PaletteComponents.groups.contains(name) {
                let group = try mapping(value, at: "\(path).\(key)")
                let children = try flatten(group, prefix: name + ".", path: "\(path).\(key)")
                result.merge(children) { _, last in last }
            } else {
                throw InvalidPalette(path: "\(path).\(key)", reason: "unknown key")
            }
        }
        return result
    }

    func overlay(_ other: Self) -> Self {
        Self(colors: colors.merging(other.colors, uniquingKeysWith: Self.mergeModes),
             components: components.merging(other.components, uniquingKeysWith: Self.mergeModes))
    }

    private static func mergeModes(_ old: ConfigurationValue, _ new: ConfigurationValue) -> ConfigurationValue {
        guard case let .mapping(newModes) = new, !newModes.isEmpty,
              Set(newModes.keys).isSubset(of: PaletteResolver.modeKeys) else { return new }
        // A scalar is also a valid shared value for all ordinary and contrast appearances.
        var existing: [String: ConfigurationValue]
        if case let .mapping(oldModes) = old, Set(oldModes.keys).isSubset(of: PaletteResolver.modeKeys) {
            existing = oldModes
        } else {
            existing = ["normal": old]
        }
        // A group override outranks the inherited individual variants in its
        // group. Explicit variants in the new layer still win within that layer.
        if newModes["normal"] != nil {
            existing.removeValue(forKey: PaletteAppearance.light.rawValue)
            existing.removeValue(forKey: PaletteAppearance.dark.rawValue)
        }
        if newModes["high_contrast"] != nil {
            existing.removeValue(forKey: PaletteAppearance.lightContrast.rawValue)
            existing.removeValue(forKey: PaletteAppearance.darkContrast.rawValue)
        }
        return .mapping(existing.merging(newModes) { _, newValue in newValue })
    }
}

private enum PaletteComponents {
    static let paints = Set([
        "accent_fill", "accent_outline",
        "buttons.primary.background", "buttons.primary.text", "buttons.secondary.tint",
        "buttons.toolbar.text", "buttons.selected_segment.tint", "buttons.favorite_selected.icon",
        "calendar.month.background", "calendar.month.text", "calendar.day.background", "calendar.day.text",
        "calendar.day.border", "event_search.match_text", "selected_card.background", "selected_card.border",
        "subtask.completed_checkmark", "timer.idle_background", "timer.running_background", "timer.finished_overlay",
        "timer.start_button.background", "timer.start_button.text",
        "timer.selected_preset.text", "timer.selected_preset.background", "timer.selected_preset.border",
        "timer.completion_alert.background", "timer.completion_alert.title", "timer.completion_alert.detail",
        "timer.completion_alert.border", "timer.completion_alert.icon", "money.operation_text.income",
        "money.operation_text.expense", "money.today_chart.income", "money.today_chart.expense",
        "money.period_chart.income", "money.period_chart.expense", "money.history_chart.income",
        "money.history_chart.expense", "money.history_chart.grid", "money.balance_button.background",
        "money.balance_button.text", "money.balance_button.pressed_background", "deletion.color",
        "material_error.color", "note_editor.background", "note_editor.text", "note_editor.placeholder",
        "attachment_thumbnail.fallback_icon", "attachment_thumbnail.background", "text_attachment_reader.text",
        "text_attachment_reader.search_match", "attachment_pdf.background", "emoji.page_selected", "emoji.page_unselected",
        "money.history_chart.range_selected_background", "money.history_chart.range_selected_text",
        "money.spending_tiles.text",
        "money.spending_tiles.selection_outline" // Accepted for profiles from the earlier preview.
    ]).union(MoneySpendingTileTone.allCases.map(\.paintKey))
    static let opacities: Set<String> = [
        "money.today_chart.hover_fill_opacity", "money.today_chart.focus_fill_opacity",
        "money.history_chart.guide_opacity", "money.balance_button.disabled_opacity",
        "deletion.background_opacity", "deletion.border_opacity", "material_error.background_opacity",
        "material_error.border_opacity"
    ]
    static let groups: Set<String> = Set(paints.union(opacities).flatMap { name in
        name.indices.filter { name[$0] == "." }.map { String(name[..<$0]) }
    })
    static let namedPaints: Set<String> = ["accent_fill", "accent_outline"]
}

private struct PaletteResolver {
    static let modeKeys: Set<String> = Set(PaletteAppearance.allCases.map(\.rawValue) + ["normal", "high_contrast"])
    let input: PaletteInput
    let appearance: PaletteAppearance

    func role(_ role: PaletteRole, trail: Set<String> = []) throws -> PalettePaint {
        let path = "colors." + role.rawValue
        guard !trail.contains(path) else { throw InvalidPalette(path: path, reason: "cyclic color reference") }
        let visited = trail.union([path])
        if let value = input.colors[role.rawValue], let resolved = try paint(value, at: path, trail: visited) {
            return resolved
        }
        switch (role, appearance.scheme) {
        case (.accentInk, .dark): return try self.role(.accent, trail: visited)
        case (.onAccent, .dark): return try self.role(.canvas, trail: visited)
        case (.elevated, .light): return try self.role(.surface, trail: visited)
        default: return .standard(role)
        }
    }

    func component(_ key: String, trail: Set<String> = []) throws -> PalettePaint? {
        let path = "components." + key
        guard let value = input.components[key] else { return nil }
        guard !trail.contains(path) else { throw InvalidPalette(path: path, reason: "cyclic color reference") }
        return try paint(value, at: path, trail: trail.union([path]))
    }

    private func paint(_ value: ConfigurationValue, at path: String, trail: Set<String>) throws -> PalettePaint? {
        if case let .mapping(object) = value {
            if object["color"] != nil || object["opacity"] != nil {
                try PaletteInput.checkKeys(object, ["color", "opacity"], at: path)
                guard let color = object["color"] else { throw InvalidPalette(path: path, reason: "missing color") }
                guard let paint = try paint(color, at: path + ".color", trail: trail) else { return nil }
                let alpha = try object["opacity"].flatMap { try opacity($0, at: path + ".opacity") }
                return alpha.map { .opacity(paint, $0) } ?? paint
            }
            let selected = try selectMode(object, at: path)
            return try selected.flatMap { try paint($0, at: path, trail: trail) }
        }

        guard case let .string(color) = value else {
            throw InvalidPalette(path: path, reason: "expected a color, reference or appearance mapping")
        }
        if let role = PaletteRole(rawValue: color) { return try self.role(role, trail: trail) }
        if PaletteComponents.namedPaints.contains(color) {
            if let paint = try component(color, trail: trail) { return paint }
            let isFill = color == "accent_fill"
            let alpha = isFill ? (appearance.highContrast ? 0.22 : 0.10) : (appearance.highContrast ? 1 : 0.50)
            return try .opacity(role(.accent, trail: trail), alpha)
        }
        if color.hasPrefix("system:"), let system = PaletteSystemColor(rawValue: String(color.dropFirst(7))) {
            return .system(system)
        }
        if let rgb = Self.rgb(color) { return rgb }
        throw InvalidPalette(path: path, reason: "invalid color or unknown reference")
    }

    func opacity(_ value: ConfigurationValue, at path: String) throws -> Double? {
        if case let .mapping(object) = value {
            let selected = try selectMode(object, at: path)
            return try selected.flatMap { try opacity($0, at: path) }
        }
        guard case let .number(value) = value, value.isFinite, (0...1).contains(value) else {
            throw InvalidPalette(path: path, reason: "opacity must be between 0 and 1")
        }
        return value
    }

    private func selectMode(_ values: [String: ConfigurationValue], at path: String) throws -> ConfigurationValue? {
        try PaletteInput.checkKeys(values, Self.modeKeys, at: path)
        if appearance.highContrast {
            return values[appearance.rawValue] ?? values["high_contrast"]
                ?? values[appearance.base.rawValue] ?? values["normal"]
        }
        return values[appearance.rawValue] ?? values["normal"]
    }

    private static func rgb(_ value: String) -> PalettePaint? {
        if value.hasPrefix("#") {
            let hex = value.dropFirst()
            guard [6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit),
                  let bytes = UInt32(hex, radix: 16) else { return nil }
            let rgba = hex.count == 6 ? (bytes << 8) | 0xff : bytes
            return .rgba(Double((rgba >> 24) & 0xff) / 255, Double((rgba >> 16) & 0xff) / 255,
                         Double((rgba >> 8) & 0xff) / 255, Double(rgba & 0xff) / 255)
        }
        guard value.hasPrefix("rgb("), value.hasSuffix(")") else { return nil }
        let sections = value.dropFirst(4).dropLast().split(separator: "/", omittingEmptySubsequences: false)
        guard sections.count == 1 || sections.count == 2 else { return nil }
        let channels = sections[0].split(whereSeparator: \.isWhitespace)
        guard channels.count == 3,
              let red = channel(channels[0], divisor: 255),
              let green = channel(channels[1], divisor: 255),
              let blue = channel(channels[2], divisor: 255) else { return nil }
        let alpha = sections.count == 2
            ? channel(Substring(sections[1].trimmingCharacters(in: .whitespaces)), divisor: 1) : 1
        return alpha.map { .rgba(red, green, blue, $0) }
    }

    private static func channel(_ value: Substring, divisor: Double) -> Double? {
        let percentage = value.hasSuffix("%")
        guard let numeric = Double(percentage ? value.dropLast() : value), numeric.isFinite else { return nil }
        let scaled = numeric / (percentage ? 100 : divisor)
        return (0...1).contains(scaled) ? scaled : nil
    }
}

private struct PaletteModeValues: Sendable {
    var colors: [PaletteRole: PalettePaint] = [:]
    var components: [String: PalettePaint] = [:]
    var opacities: [String: Double] = [:]

    init() {}

    init(input: PaletteInput, appearance: PaletteAppearance) throws {
        let resolver = PaletteResolver(input: input, appearance: appearance)
        for role in PaletteRole.allCases {
            colors[role] = try resolver.role(role)
        }
        for key in input.components.keys.sorted() {
            if PaletteComponents.opacities.contains(key), let value = input.components[key] {
                opacities[key] = try resolver.opacity(value, at: "components." + key)
            } else {
                components[key] = try resolver.component(key)
            }
        }
    }
}

package struct WindowPalette: Sendable {
    private let values: [PaletteAppearance: PaletteModeValues]
    let highContrast: Bool
    static let standard = Self(values: [:])

    private init(values: [PaletteAppearance: PaletteModeValues], highContrast: Bool = false) {
        self.values = values
        self.highContrast = highContrast
    }

    fileprivate init(input: PaletteInput) throws {
        var modes: [PaletteAppearance: PaletteModeValues] = [:]
        for appearance in PaletteAppearance.allCases {
            modes[appearance] = try PaletteModeValues(input: input, appearance: appearance)
        }
        values = modes
        highContrast = false
    }

    func withContrast(_ highContrast: Bool) -> Self { Self(values: values, highContrast: highContrast) }

    private func role(_ key: PaletteRole, for scheme: ColorScheme, highContrast: Bool) -> Color {
        let appearance = PaletteAppearance(scheme, highContrast: highContrast)
        return values[appearance]?.colors[key]?.color(appearance) ?? key.standard(appearance)
    }

    package func color(
        _ key: String, for scheme: ColorScheme, highContrast: Bool, fallback: @autoclosure () -> Color
    ) -> Color {
        let appearance = PaletteAppearance(scheme, highContrast: highContrast)
        return values[appearance]?.components[key]?.color(appearance) ?? fallback()
    }

    package func native(
        _ key: String, for scheme: ColorScheme, highContrast: Bool, drawingIn effectiveAppearance: NSAppearance? = nil,
        fallback: @autoclosure () -> NSColor
    ) -> NSColor {
        let appearance = PaletteAppearance(scheme, highContrast: highContrast)
        return appearance.drawing(in: effectiveAppearance) {
            values[appearance]?.components[key]?.native(appearance) ?? fallback()
        }
    }

    package func nativeLayerColor(
        _ key: String, for scheme: ColorScheme, highContrast: Bool, drawingIn effectiveAppearance: NSAppearance? = nil,
        fallback: @autoclosure () -> NSColor
    ) -> CGColor {
        let appearance = PaletteAppearance(scheme, highContrast: highContrast)
        return appearance.drawing(in: effectiveAppearance) {
            (values[appearance]?.components[key]?.native(appearance) ?? fallback()).cgColor
        }
    }

    func opacity(_ key: String, for scheme: ColorScheme, highContrast: Bool, fallback: Double) -> Double {
        values[PaletteAppearance(scheme, highContrast: highContrast)]?.opacities[key] ?? fallback
    }

    func accent(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.accent, for: scheme, highContrast: highContrast)
    }

    func ink(for scheme: ColorScheme, highContrast: Bool? = nil) -> Color {
        role(.ink, for: scheme, highContrast: highContrast ?? self.highContrast)
    }

    package func canvas(for scheme: ColorScheme, highContrast: Bool? = nil) -> Color {
        role(.canvas, for: scheme, highContrast: highContrast ?? self.highContrast)
    }

    func surface(for scheme: ColorScheme, elevated: Bool, highContrast: Bool) -> Color {
        role(elevated ? .elevated : .surface, for: scheme, highContrast: highContrast)
    }

    func timerSurface(for scheme: ColorScheme, highContrast: Bool? = nil) -> Color {
        role(.timerSurface, for: scheme, highContrast: highContrast ?? self.highContrast)
    }

    func stroke(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.border, for: scheme, highContrast: highContrast)
    }

    func accentSurface(for scheme: ColorScheme, highContrast: Bool) -> Color {
        color("accent_fill", for: scheme, highContrast: highContrast,
              fallback: accent(for: scheme, highContrast: highContrast).opacity(highContrast ? 0.22 : 0.1))
    }

    func accentBorder(for scheme: ColorScheme, highContrast: Bool) -> Color {
        color("accent_outline", for: scheme, highContrast: highContrast,
              fallback: accent(for: scheme, highContrast: highContrast).opacity(highContrast ? 1 : 0.5))
    }

    func secondaryInk(for scheme: ColorScheme, highContrast: Bool? = nil) -> Color {
        role(.secondaryInk, for: scheme, highContrast: highContrast ?? self.highContrast)
    }

    func completedCheck(for scheme: ColorScheme, highContrast: Bool) -> Color {
        color("subtask.completed_checkmark", for: scheme, highContrast: highContrast,
              fallback: role(.completed, for: scheme, highContrast: highContrast))
    }

    func accentInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.accentInk, for: scheme, highContrast: highContrast)
    }

    func onAccent(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.onAccent, for: scheme, highContrast: highContrast)
    }

    func selectedSegment(for scheme: ColorScheme, highContrast: Bool) -> Color {
        color("buttons.selected_segment.tint", for: scheme, highContrast: highContrast,
              fallback: role(.selectedSegment, for: scheme, highContrast: highContrast))
    }

    func finishedColor(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.timerFinished, for: scheme, highContrast: highContrast)
    }

    func todayColor(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.today, for: scheme, highContrast: highContrast)
    }

    func warningInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.warning, for: scheme, highContrast: highContrast)
    }

    func error(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.validation, for: scheme, highContrast: highContrast)
    }

    func destructive(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.destructive, for: scheme, highContrast: highContrast)
    }

    func incomeInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        role(.moneyIncome, for: scheme, highContrast: highContrast)
    }

    func nativePrimary(for scheme: ColorScheme) -> Color {
        role(.nativePrimary, for: scheme, highContrast: highContrast)
    }

    func nativeSecondary(for scheme: ColorScheme) -> Color {
        role(.nativeSecondary, for: scheme, highContrast: highContrast)
    }

    func materialErrorBackground(for scheme: ColorScheme) -> Color {
        color("material_error.color", for: scheme, highContrast: highContrast,
              fallback: error(for: scheme, highContrast: highContrast))
            .opacity(opacity("material_error.background_opacity", for: scheme, highContrast: highContrast, fallback: 0.10))
    }

    func materialErrorBorder(for scheme: ColorScheme) -> Color {
        color("material_error.color", for: scheme, highContrast: highContrast,
              fallback: error(for: scheme, highContrast: highContrast))
            .opacity(opacity("material_error.border_opacity", for: scheme, highContrast: highContrast, fallback: 0.45))
    }
}

extension WindowPalette {
    package func spendingTileFill(_ tone: MoneySpendingTileTone, for scheme: ColorScheme, highContrast: Bool) -> Color {
        color(tone.paintKey, for: scheme, highContrast: highContrast,
              fallback: tone.standard(PaletteAppearance(scheme, highContrast: highContrast)))
    }

    package func spendingTileInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        let rgb: UInt32
        switch PaletteAppearance(scheme, highContrast: highContrast) {
        case .light: rgb = 0x362118
        case .dark: rgb = 0xFFF4ED
        case .lightContrast: rgb = 0x24140E
        case .darkContrast: rgb = 0xFFFFFF
        }
        return color("money.spending_tiles.text", for: scheme, highContrast: highContrast,
                     fallback: spendingTileColor(rgb))
    }

}

private struct CountdownWindowPaletteKey: EnvironmentKey {
    static let defaultValue = WindowPalette.standard
}

extension EnvironmentValues {
    var countdownPalette: WindowPalette {
        get { self[CountdownWindowPaletteKey.self] }
        set { self[CountdownWindowPaletteKey.self] = newValue }
    }
}
