import AppKit
import CountdownManagerUI
import Foundation
import SwiftUI

@MainActor
func testNativePaletteDrawingAppearance() throws {
    let palette = try ApplicationPalette.resolve([
        "components": .mapping([
            "note_editor": .mapping([
                "text": .mapping(["color": .string("system:text"), "opacity": .number(0.5)])
            ]),
            "timer": .mapping([
                "completion_alert": .mapping(["background": .string("system:text_background")])
            ])
        ])
    ]).mini
    guard let aqua = NSAppearance(named: .aqua), let dark = NSAppearance(named: .darkAqua) else {
        preconditionFailure("AppKit must provide both standard appearances")
    }
    var darkNativeBackground: CGColor?
    var darkNativeText: NSColor?
    dark.performAsCurrentDrawingAppearance {
        darkNativeBackground = NSColor.textBackgroundColor.cgColor
        darkNativeText = NSColor.textColor.withAlphaComponent(0.5).usingColorSpace(.sRGB)
    }
    aqua.performAsCurrentDrawingAppearance {
        let background = palette.nativeLayerColor(
            "timer.completion_alert.background", for: .dark, highContrast: false, drawingIn: dark, fallback: .clear
        )
        let text = palette.native(
            "note_editor.text", for: .dark, highContrast: false, drawingIn: dark, fallback: .clear
        ).usingColorSpace(.sRGB)
        precondition(background == darkNativeBackground, "Layer color must resolve under the target window appearance")
        precondition(text == darkNativeText, "System color with opacity must retain the target appearance")
    }
}

@MainActor
func testApplicationAppearancePreferences() {
    let suite = "local.countdownmanager.appearance-checks.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
        preconditionFailure("Cannot create isolated appearance preferences")
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = ApplicationPreferences(defaults: defaults)
    precondition(settings.selection == .system)
    precondition(settings.colorScheme(overriding: nil) == nil)
    precondition(settings.nativeAppearance(overriding: nil) == nil)
    precondition(defaults.object(forKey: ApplicationPreferences.preferenceKey) == nil)
    precondition(ApplicationAppearanceSelection.allCases.map(\.title) == ["Системная", "Светлая", "Тёмная"])

    for selection in ApplicationAppearanceSelection.allCases {
        settings.setSelection(selection)
        let restored = ApplicationPreferences(defaults: defaults)
        precondition(restored.selection == selection)
        let expected: ColorScheme? = selection == .system ? nil : (selection == .dark ? .dark : .light)
        precondition(settings.colorScheme(overriding: nil) == expected)
        precondition(restored.colorScheme(overriding: nil) == expected)
        for captureScheme in [ColorScheme.dark, .light] {
            precondition(settings.colorScheme(overriding: captureScheme) == captureScheme)
            precondition(settings.nativeAppearance(overriding: captureScheme)?.name
                         == (captureScheme == .dark ? NSAppearance.Name.darkAqua : .aqua))
            precondition(settings.selection == selection)
            precondition(restored.selection == selection)
        }
    }

    settings.setSelection(.system)
    precondition(ApplicationPreferences(defaults: defaults).selection == .system)
    precondition(settings.nativeAppearance(overriding: nil) == nil)
    defaults.set("future-appearance", forKey: ApplicationPreferences.preferenceKey)
    precondition(ApplicationPreferences(defaults: defaults).selection == .system)
    defaults.set(42, forKey: ApplicationPreferences.preferenceKey)
    precondition(ApplicationPreferences(defaults: defaults).selection == .system)
}

@MainActor
func testConfiguredWindowPalette() throws {
    let profile = try ApplicationPalette.resolve([
        "colors": .mapping([
            "window_background": .mapping([
                "light": .string("#224466"),
                "dark": .string("#102030"),
                "dark_high_contrast": .string("#081018")
            ]),
            "accent": .string("rgb(20% 40% 60% / 50%)"),
            "accent_text": .string("accent")
        ]),
        "components": .mapping([
            "accent_fill": .mapping(["color": .string("accent"), "opacity": .number(0.5)]),
            "timer": .mapping([
                "selected_preset": .mapping(["background": .string("accent_fill")])
            ]),
            "buttons": .mapping(["primary": .mapping(["background": .string("accent_text")])])
        ]),
        "mini": .mapping(["colors": .mapping(["window_background": .mapping(["dark": .string("#ABCDEF")])])]),
        "desktop": .mapping([
            "components": .mapping([
                "buttons": .mapping(["primary": .mapping(["background": .string("#FF0000")])])
            ])
        ])
    ])

    requireChannels(profile.mini.canvas(for: .dark), expected: [171.0 / 255, 205.0 / 255, 239.0 / 255, 1])
    requireChannels(profile.desktop.canvas(for: .dark), expected: [16.0 / 255, 32.0 / 255, 48.0 / 255, 1])
    for window in [profile.mini, profile.desktop] {
        requireChannels(window.canvas(for: .dark, highContrast: true), expected: [8.0 / 255, 16.0 / 255, 24.0 / 255, 1])
        requireChannels(window.canvas(for: .light, highContrast: true), expected: [34.0 / 255, 68.0 / 255, 102.0 / 255, 1])
        requireChannels(window.color("timer.selected_preset.background", for: .light, highContrast: true, fallback: .clear),
                        expected: [0.2, 0.4, 0.6, 0.25])
    }
    requireChannels(profile.mini.color("buttons.primary.background", for: .dark, highContrast: false, fallback: .clear),
                    expected: [0.2, 0.4, 0.6, 0.5])
    requireChannels(profile.desktop.color("buttons.primary.background", for: .dark, highContrast: false, fallback: .clear),
                    expected: [1, 0, 0, 1])

    // The shipped finished overlay is a color with opacity. An appearance override is
    // a complete paint for that appearance and leaves the other appearances intact.
    let overriddenOverlay = try ApplicationPalette.resolve([
        "components": .mapping(["timer": .mapping(["finished_overlay": .mapping(["dark": .string("#CC6633")])])])
    ], defaults: [
        "components": .mapping([
            "timer": .mapping([
                "finished_overlay": .mapping(["color": .string("timer_finished"), "opacity": .number(0.10)])
            ])
        ])
    ])
    requireChannels(overriddenOverlay.mini.color("timer.finished_overlay", for: .dark, highContrast: false, fallback: .clear),
                    expected: [0.8, 0.4, 0.2, 1])
    requireChannels(overriddenOverlay.desktop.color("timer.finished_overlay", for: .light,
                                                     highContrast: false, fallback: .clear),
                    expected: [0.64, 0.32, 0, 0.10])

    let groupOverrides = try ApplicationPalette.resolve([
        "colors": .mapping([
            "window_background": .mapping([
                "normal": .string("#B30000"),
                "high_contrast": .string("#00A600"),
                "dark_high_contrast": .string("#000099")
            ])
        ])
    ], defaults: [
        "colors": .mapping([
            "window_background": .mapping([
                "light": .string("#FFEEAA"),
                "dark": .string("#132435"),
                "light_high_contrast": .string("#FFFFFF"),
                "dark_high_contrast": .string("#161616")
            ])
        ])
    ])
    for scheme in [ColorScheme.light, .dark] {
        requireChannels(groupOverrides.mini.canvas(for: scheme), expected: [179.0 / 255, 0, 0, 1])
    }
    requireChannels(groupOverrides.desktop.canvas(for: .light, highContrast: true), expected: [0, 166.0 / 255, 0, 1])
    requireChannels(groupOverrides.desktop.canvas(for: .dark, highContrast: true), expected: [0, 0, 153.0 / 255, 1])

    let invalidProfiles: [[String: ConfigurationValue]] = [
        ["colors": .mapping(["accent": .string("#12345")])],
        ["colors": .mapping(["accent": .string("window_background"), "window_background": .string("accent")])],
        ["colors": .mapping(["accent": .mapping(["contrast": .string("#FFFFFF")])])],
        ["components": .mapping(["accent_fill": .mapping(["color": .string("accent_fill")])])],
        ["components": .mapping(["accent_fill": .mapping(["color": .string("accent"), "opacity": .number(2)])])],
        ["components": .mapping(["buttons.primary.background": .string("#FFFFFF")])],
        ["desktop": .mapping(["components": .mapping(["misspelled": .string("#FFFFFF")])])]
    ]
    for invalid in invalidProfiles {
        do {
            _ = try ApplicationPalette.resolve(invalid)
            preconditionFailure("Malformed palette was accepted")
        } catch {
            precondition(error.localizedDescription.contains(":"), "Palette errors identify the failing key")
        }
    }

    try testSpendingTilePalette()
}

@MainActor
private func testSpendingTilePalette() throws {
    let defaults: [String: ConfigurationValue] = [
        "components": .mapping(["money": .mapping(["spending_tiles": .mapping([
            "clay": .mapping([
                "light": .string("#EEEEDD"), "dark": .string("#223344"),
                "light_high_contrast": .string("#FFFFEE"), "dark_high_contrast": .string("#112233")
            ]),
            "terracotta": .string("#884444"),
            "brick": .string("#773322"),
            "income_sage": .mapping(["light": .string("#C1D9BA"), "dark": .string("#365D47")]),
            "text": .string("#F0EEDD")
        ])])])
    ]
    let palette = try ApplicationPalette.resolve([
        "desktop": .mapping(["components": .mapping(["money": .mapping(["spending_tiles": .mapping([
            "clay": .mapping(["dark": .string("#27596A")]),
            "income_sage": .mapping(["dark": .string("#286053")]),
            "selection_outline": .string("#DDCCBB"),
            "text": .mapping(["dark": .string("#FBF8F0")])
        ])])])])
    ], defaults: defaults)

    requireSwatch(palette.desktop.spendingTileFill(.clay, for: .dark, highContrast: false), 0x27596A)
    requireSwatch(palette.mini.spendingTileFill(.clay, for: .dark, highContrast: false), 0x223344)
    requireSwatch(palette.desktop.spendingTileFill(.clay, for: .light, highContrast: false), 0xEEEEDD)
    requireSwatch(palette.desktop.spendingTileFill(.clay, for: .light, highContrast: true), 0xFFFFEE)
    requireSwatch(palette.desktop.spendingTileFill(.clay, for: .dark, highContrast: true), 0x112233)
    requireSwatch(palette.desktop.spendingTileFill(.terracotta, for: .dark, highContrast: false), 0x884444)
    requireSwatch(palette.desktop.spendingTileFill(.brick, for: .dark, highContrast: false), 0x773322)
    requireSwatch(palette.desktop.spendingTileInk(for: .dark, highContrast: false), 0xFBF8F0)
    requireSwatch(palette.desktop.spendingTileInk(for: .light, highContrast: true), 0xF0EEDD)
    requireSwatch(palette.desktop.spendingTileFill(.sage, for: .dark, highContrast: false), 0x286053)
    requireSwatch(palette.desktop.spendingTileFill(.sage, for: .light, highContrast: false), 0xC1D9BA)
    requireSwatch(palette.mini.spendingTileFill(.sage, for: .dark, highContrast: false), 0x365D47)

    let shipped = ApplicationPalette.standard.desktop
    requireSwatch(shipped.spendingTileFill(.clay, for: .light, highContrast: false), 0xEDC29C)
    requireSwatch(shipped.spendingTileFill(.clay, for: .dark, highContrast: true), 0x78472D)
    requireSwatch(shipped.spendingTileInk(for: .light, highContrast: true), 0x24140E)
    requireSwatch(shipped.spendingTileFill(.fern, for: .light, highContrast: true), 0xB6DEC5)
    requireSwatch(shipped.spendingTileFill(.pine, for: .dark, highContrast: true), 0x224534)

    let earlierPreview = ApplicationConfiguration.parse(Data("""
        palette:
          desktop:
            components:
              money:
                spending_tiles:
                  selection_outline: "#DDCCBB"
                  income_sage: "#426B4A"
        """.utf8))
    precondition(earlierPreview.issues.isEmpty)
}

@MainActor
private func requireSwatch(_ color: Color, _ rgb: UInt32) {
    requireChannels(color, expected: [Double((rgb >> 16) & 0xff) / 255,
                                      Double((rgb >> 8) & 0xff) / 255,
                                      Double(rgb & 0xff) / 255, 1])
}

@MainActor
private func requireChannels(_ color: Color, expected: [Double]) {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else {
        preconditionFailure("Expected a resolved sRGB color")
    }
    let resolved = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
    precondition(zip(resolved, expected).allSatisfy { abs(Double($0.0) - $0.1) < 0.005 },
                 "Unexpected palette swatch: \(resolved), expected \(expected)")
}
