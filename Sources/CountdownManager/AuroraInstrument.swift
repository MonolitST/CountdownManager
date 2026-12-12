import AppKit
import SwiftUI
import CountdownCore

final class AuroraAccessibilitySettings: ObservableObject {
    @Published private(set) var prefersHighContrast: Bool
    @Published private(set) var prefersReducedMotion: Bool
    let palette: ApplicationPalette

    private var displayOptionsObserver: NSObjectProtocol?
    private var isolatedCaptureOverride: Bool?
    private var isolatedReduceMotionOverride: Bool?

    init(palette: ApplicationPalette = .standard) {
        self.palette = palette
        prefersHighContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        prefersReducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            prefersHighContrast = isolatedCaptureOverride
                ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            prefersReducedMotion = isolatedReduceMotionOverride
                ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    deinit {
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
    }

    var isolatedCaptureOverrideValue: Bool? { isolatedCaptureOverride }
    var isolatedReduceMotionOverrideValue: Bool? { isolatedReduceMotionOverride }

    func setIsolatedCaptureOverrides(highContrast: Bool?, reduceMotion: Bool?) {
        // Smoke and capture modes validate their isolated test home before constructing this UI.
        guard UISmokeConfiguration.wasRequested else { return }
        isolatedCaptureOverride = highContrast
        isolatedReduceMotionOverride = reduceMotion
        prefersHighContrast = highContrast ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        prefersReducedMotion = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

enum AuroraInstrument {
    static let cardCornerRadius: CGFloat = 8
    static let controlCornerRadius: CGFloat = 8
    static let inputCornerRadius: CGFloat = 4
    static let emojiCornerRadius: CGFloat = 5

    static func accent(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if scheme == .dark {
            return highContrast ? Color(red: 1, green: 0.75, blue: 0.63) : Color(red: 0.96, green: 0.61, blue: 0.5)
        }
        return highContrast ? Color(red: 0.63, green: 0.17, blue: 0.1) : Color(red: 0.718, green: 0.278, blue: 0.173)
    }

    static func ink(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 236.0 / 255, green: 236.0 / 255, blue: 238.0 / 255)
            : Color(red: 0.19, green: 0.15, blue: 0.13)
    }

    static func canvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 28.0 / 255, green: 29.0 / 255, blue: 31.0 / 255)
            : Color(red: 0.98, green: 0.96, blue: 0.93)
    }

    static func surface(for scheme: ColorScheme, elevated: Bool, highContrast: Bool) -> Color {
        if scheme == .dark {
            return elevated ? Color(red: 45.0 / 255, green: 46.0 / 255, blue: 49.0 / 255)
                : Color(red: 36.0 / 255, green: 37.0 / 255, blue: 39.0 / 255)
        }
        return highContrast ? .white : Color(red: 1, green: 0.98, blue: 0.95)
    }

    static func timerSurface(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 41.0 / 255, green: 42.0 / 255, blue: 45.0 / 255)
            : Color(red: 0.95, green: 0.92, blue: 0.87)
    }

    static func stroke(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if highContrast {
            return scheme == .dark ? Color(red: 177.0 / 255, green: 178.0 / 255, blue: 183.0 / 255)
                : Color(red: 0.36, green: 0.28, blue: 0.22)
        }
        return scheme == .dark ? Color(red: 139.0 / 255, green: 141.0 / 255, blue: 149.0 / 255).opacity(0.38)
            : Color(red: 0.68, green: 0.55, blue: 0.36).opacity(0.3)
    }

    static func accentSurface(for scheme: ColorScheme, highContrast: Bool) -> Color {
        accent(for: scheme, highContrast: highContrast).opacity(highContrast ? 0.22 : 0.1)
    }

    static func accentBorder(for scheme: ColorScheme, highContrast: Bool) -> Color {
        accent(for: scheme, highContrast: highContrast).opacity(highContrast ? 1 : 0.5)
    }

    static func secondaryInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 177.0 / 255, green: 178.0 / 255, blue: 183.0 / 255)
            : Color(red: 0.45, green: 0.36, blue: 0.29)
    }

    static func completedCheck(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if highContrast {
            return scheme == .dark ? Color(red: 152.0 / 255, green: 154.0 / 255, blue: 161.0 / 255)
                : Color(red: 0.38, green: 0.35, blue: 0.32)
        }
        return scheme == .dark ? Color(red: 126.0 / 255, green: 128.0 / 255, blue: 135.0 / 255)
            : Color(red: 0.48, green: 0.44, blue: 0.4)
    }

    static func accentInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        scheme == .dark ? accent(for: scheme, highContrast: highContrast)
            : Color(red: highContrast ? 0.57 : 0.7, green: 0.2, blue: 0.12)
    }

    static func finishedColor(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if scheme == .dark {
            return highContrast ? Color(red: 1, green: 0.82, blue: 0.54) : Color(red: 1, green: 0.7, blue: 0.36)
        }
        return highContrast ? Color(red: 0.51, green: 0.24, blue: 0) : Color(red: 0.64, green: 0.32, blue: 0)
    }

    static func todayColor(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if scheme == .dark {
            return highContrast ? Color(red: 0.55, green: 0.94, blue: 0.75) : Color(red: 0.4, green: 0.85, blue: 0.65)
        }
        return Color(red: 0, green: highContrast ? 0.32 : 0.39, blue: 0.23)
    }

    static func warningInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if scheme == .dark {
            return highContrast ? Color(red: 1, green: 0.84, blue: 0.63)
                : Color(red: 0.882, green: 0.714, blue: 0.478)
        }
        return highContrast ? Color(red: 0.4, green: 0.23, blue: 0.05)
            : Color(red: 0.506, green: 0.333, blue: 0.11)
    }
}

private struct AuroraPrimaryActionModifier: ViewModifier {
    @Environment(\.countdownPalette) private var palette
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(palette.color("buttons.primary.background", for: colorScheme,
                                highContrast: accessibilitySettings.prefersHighContrast,
                                fallback: palette.accent(for: colorScheme, highContrast: palette.highContrast)))
            .foregroundStyle(palette.color("buttons.primary.text", for: colorScheme, highContrast: palette.highContrast,
                                           fallback: palette.onAccent(for: colorScheme, highContrast: palette.highContrast)))
            .font(.system(size: 12))
    }
}

private struct AuroraSecondaryActionModifier: ViewModifier {
    @Environment(\.countdownPalette) private var palette
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(palette.color("buttons.secondary.tint", for: colorScheme,
                                highContrast: accessibilitySettings.prefersHighContrast,
                                fallback: palette.accent(for: colorScheme, highContrast: palette.highContrast)))
            .font(.system(size: 12))
    }
}

private struct AuroraToolbarActionModifier: ViewModifier {
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .font(.system(size: 13))
            .foregroundStyle(palette.color("buttons.toolbar.text", for: colorScheme, highContrast: palette.highContrast,
                                           fallback: palette.ink(for: colorScheme)))
    }
}

extension View {
    func auroraPrimaryAction() -> some View {
        modifier(AuroraPrimaryActionModifier())
    }

    func auroraSecondaryAction() -> some View {
        modifier(AuroraSecondaryActionModifier())
    }

    func auroraToolbarAction() -> some View {
        modifier(AuroraToolbarActionModifier())
    }
}

struct AuroraToolbarLabel: View {
    let title: String
    let systemImage: String
    let showsMenuIndicator: Bool

    var body: some View {
        HStack(spacing: 6) {
            Label(title, systemImage: systemImage)
            if showsMenuIndicator {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9))
                    .accessibilityHidden(true)
            }
        }
    }
}

struct AuroraSymbolAction: View {
    @Environment(\.countdownPalette) private var palette
    enum Surface {
        case desktop
        case desktopDetail
        case mini
    }

    enum Tone {
        case ink
        case secondary
        case accent
    }

    let symbolName: String
    let surface: Surface
    let tone: Tone
    let role: ButtonRole?
    let accessibilityLabel: String
    let action: () -> Void
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    init(symbolName: String, surface: Surface, tone: Tone, role: ButtonRole? = nil, accessibilityLabel: String,
         action: @escaping () -> Void) {
        self.symbolName = symbolName
        self.surface = surface
        self.tone = tone
        self.role = role
        self.accessibilityLabel = accessibilityLabel
        self.action = action
    }

    private var foreground: Color {
        switch tone {
        case .ink:
            return palette.ink(for: colorScheme)
        case .secondary:
            return palette.secondaryInk(for: colorScheme)
        case .accent:
            let contrast = accessibilitySettings.prefersHighContrast
            return palette.color("buttons.favorite_selected.icon", for: colorScheme, highContrast: contrast,
                                 fallback: palette.accent(for: colorScheme, highContrast: contrast))
        }
    }

    @ViewBuilder var body: some View {
        switch surface {
        case .desktop:
            button.buttonStyle(.borderless)
        case .desktopDetail:
            button.buttonStyle(DesktopDetailSymbolButtonStyle(symbol: symbolName,
                reduceMotion: accessibilitySettings.prefersReducedMotion))
        case .mini:
            button.buttonStyle(.plain)
        }
    }

    private var button: some View {
        Button(role: role, action: action) {
            Image(systemName: symbolName)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .foregroundStyle(foreground)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct DesktopDetailSymbolButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let symbol: String
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiSmokeControl(id: "desktop.pressedSymbol." + symbol)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

enum AuroraTimerAppearance {
    case idle
    case running
    case finished
}

struct AuroraPanelCanvas: View {
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        palette.canvas(for: colorScheme)
    }
}

struct AuroraTimerBackground: View {
    @Environment(\.countdownPalette) private var palette
    let appearance: AuroraTimerAppearance

    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        baseColor
            .overlay {
                if case .finished = appearance {
                    let contrast = accessibilitySettings.prefersHighContrast
                    palette.color("timer.finished_overlay", for: colorScheme, highContrast: contrast,
                                  fallback: palette.finishedColor(for: colorScheme, highContrast: contrast).opacity(0.1))
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.stroke(
                        for: colorScheme,
                        highContrast: accessibilitySettings.prefersHighContrast
                    ))
                    .frame(height: 1)
            }
            .accessibilityHidden(true)
    }

    private var baseColor: Color {
        let contrast = accessibilitySettings.prefersHighContrast
        switch appearance {
        case .idle:
            return palette.color("timer.idle_background", for: colorScheme, highContrast: contrast,
                                 fallback: palette.surface(for: colorScheme, elevated: false, highContrast: contrast))
        case .running, .finished:
            return palette.color("timer.running_background", for: colorScheme, highContrast: contrast,
                                 fallback: palette.timerSurface(for: colorScheme))
        }
    }
}

struct AuroraTimerPresetSelector: View {
    @Environment(\.countdownPalette) private var palette
    let presets: [Int]
    @Binding var selection: Int
    var controlIDPrefix = "timer.duration"
    var focusRequest: UUID?
    var onboardingHint: String?
    var releaseFocus: ((UUID) -> Void)?

    @Namespace private var selectionPill
    @FocusState private var focusedPreset: Int?
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(presets, id: \.self) { minutes in
                presetButton(minutes)
            }
        }
        .frame(height: 32)
        .onMoveCommand(perform: moveSelection)
        .onChange(of: focusRequest) { request in
            if request == nil { focusedPreset = nil }
        }
        .task(id: focusRequest) {
            guard focusRequest != nil else { return }
            // The lesson adds keyboard focus targets in this update. Wait for the host to install them.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            guard !Task.isCancelled else { return }
            focusedPreset = selection
        }
        .onChange(of: focusedPreset) { focused in
            if focused == nil, let focusRequest { releaseFocus?(focusRequest) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AppText.string("timer.presetLabel"))
        .uiSmokeControl(id: controlIDPrefix + ".focus", value: { focusedPreset.map(String.init) ?? "none" })
    }

    private func presetButton(_ minutes: Int) -> some View {
        let isSelected = selection == minutes
        return Button {
            select(minutes)
        } label: {
            Text(minutes == 60 ? AppText.string("timer.oneHour") : (minutes == 120 ? AppText.string("timer.twoHours") : "\(minutes)"))
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(labelColor(isSelected: isSelected))
                .transaction { transaction in
                    // Only the shared pill moves; labels update immediately without ghosting.
                    transaction.animation = nil
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .background {
                    if isSelected {
                        selectionBackground
                            .matchedGeometryEffect(id: "timer-preset-selection", in: selectionPill)
                    }
                }
        }
        .buttonStyle(.plain)
        .keyboardFocusableAction(when: focusRequest != nil) { select(minutes) }
        .auroraKeyboardFocusEffect(focusedPreset == minutes)
        .focused($focusedPreset, equals: minutes)
        .accessibilityLabel(timerPresetAccessibilityLabel(minutes))
        .accessibilityHint(isSelected ? onboardingHint ?? "" : "")
        .accessibilityValue(isSelected ? AppText.string("common.selected") : AppText.string("common.unselected"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(controlIDPrefix).\(minutes)")
        .uiSmokeControl(
            id: "\(controlIDPrefix).\(minutes)",
            action: { select(minutes) },
            value: { selection == minutes ? "selected" : "unselected" }
        )
    }

    private var selectionBackground: some View {
        let contrast = accessibilitySettings.prefersHighContrast
        return RoundedRectangle(cornerRadius: 5)
            .fill(palette.color("timer.selected_preset.background", for: colorScheme, highContrast: contrast,
                                fallback: palette.accentSurface(for: colorScheme, highContrast: contrast)))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(
                palette.color("timer.selected_preset.border", for: colorScheme, highContrast: contrast,
                              fallback: palette.stroke(for: colorScheme, highContrast: contrast)),
                lineWidth: 1
            ))
    }

    private func labelColor(isSelected: Bool) -> Color {
        guard isSelected else { return palette.secondaryInk(for: colorScheme) }
        let contrast = accessibilitySettings.prefersHighContrast
        return palette.color("timer.selected_preset.text", for: colorScheme, highContrast: contrast,
                             fallback: palette.accentInk(for: colorScheme, highContrast: contrast))
    }

    private func select(_ minutes: Int) {
        guard presets.contains(minutes), selection != minutes else { return }
        let motion = timerPresetSelectionMotion(
            reduceMotion: accessibilitySettings.prefersReducedMotion
        )
        let animation: Animation?
        switch motion {
        case .immediate:
            animation = nil
        case let .slide(duration):
            animation = .easeInOut(duration: duration)
        }
        withTransaction(Transaction(animation: animation)) {
            selection = minutes
        }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard let currentIndex = presets.firstIndex(of: focusedPreset ?? selection) else { return }
        let nextIndex: Int
        switch direction {
        case .left:
            nextIndex = max(presets.startIndex, currentIndex - 1)
        case .right:
            nextIndex = min(presets.index(before: presets.endIndex), currentIndex + 1)
        default:
            return
        }
        let minutes = presets[nextIndex]
        focusedPreset = minutes
        select(minutes)
    }
}

struct AuroraEmptyMark: View {
    @Environment(\.countdownPalette) private var palette
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Circle()
                .fill(palette.accent(
                    for: colorScheme,
                    highContrast: accessibilitySettings.prefersHighContrast
                ).opacity(0.12))
            Circle().stroke(palette.stroke(
                for: colorScheme,
                highContrast: accessibilitySettings.prefersHighContrast
            ), lineWidth: 1)
            Image(systemName: "clock")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }
}

struct AuroraLoadingPlaceholder: View {
    @Environment(\.countdownPalette) private var palette
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 8) {
            placeholder(height: 82)
            placeholder(height: 70)
        }
        .accessibilityHidden(true)
    }

    private func placeholder(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
            .fill(palette.surface(
                for: colorScheme,
                elevated: false,
                highContrast: accessibilitySettings.prefersHighContrast
            ))
            .overlay(RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius).stroke(
                palette.stroke(
                    for: colorScheme,
                    highContrast: accessibilitySettings.prefersHighContrast
                ),
                lineWidth: 1
            ))
            .frame(height: height)
    }
}
