import AppKit
import Combine
import Foundation
import SwiftUI
import CountdownCore

package let countdownTimerMaximumMinutes = 120

package func timerPresetAccessibilityLabel(_ minutes: Int) -> String {
    let value = String(minutes)
    switch AppText.pluralCategory(minutes) {
    case .one: return AppText.string("timer.presetMinuteOne", value)
    case .few: return AppText.string("timer.presetMinuteFew", value)
    case .many: return AppText.string("timer.presetMinutes", value)
    }
}

package struct TimerConfiguration: Decodable, Equatable, Sendable {
    package static let standard = TimerConfiguration(
        presetsMinutes: [3, 10, 15, 30, 40, 60, 120],
        defaultMinutes: 30,
        completionAlertSeconds: 5
    )

    // Nine 30-point targets and eight 2-point gaps fit beside Clock and Play in the mini-panel.
    private static let maximumPresetCount = 9

    package let presetsMinutes: [Int]
    package let defaultMinutes: Int
    package let completionAlertSeconds: TimeInterval

    private enum CodingKeys: String, CodingKey {
        case presetsMinutes = "presets_minutes"
        case defaultMinutes = "default_minutes"
        case completionAlertSeconds = "completion_alert_seconds"
    }

    private init(presetsMinutes: [Int], defaultMinutes: Int, completionAlertSeconds: TimeInterval) {
        self.presetsMinutes = presetsMinutes
        self.defaultMinutes = defaultMinutes
        self.completionAlertSeconds = completionAlertSeconds
    }

    package init(from decoder: Decoder) throws {
        try self.init(from: decoder, defaults: .standard)
    }

    init(from decoder: Decoder, defaults: Self) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let presets = try values.contains(.presetsMinutes)
            ? values.decode([Int].self, forKey: .presetsMinutes) : defaults.presetsMinutes
        guard let firstPreset = presets.first,
              presets.count <= Self.maximumPresetCount,
              Set(presets).count == presets.count,
              presets.allSatisfy({ (1...countdownTimerMaximumMinutes).contains($0) }) else {
            throw DecodingError.dataCorruptedError(
                forKey: .presetsMinutes, in: values,
                debugDescription: "Expected 1–9 distinct durations from 1 to 120 minutes."
            )
        }

        let fallbackDefault = presets.contains(defaults.defaultMinutes) ? defaults.defaultMinutes : firstPreset
        let selection = try values.contains(.defaultMinutes)
            ? values.decode(Int.self, forKey: .defaultMinutes) : fallbackDefault
        guard presets.contains(selection) else {
            throw DecodingError.dataCorruptedError(
                forKey: .defaultMinutes, in: values, debugDescription: "The default duration must be one of the presets."
            )
        }

        let alertSeconds = try values.contains(.completionAlertSeconds)
            ? values.decode(TimeInterval.self, forKey: .completionAlertSeconds) : defaults.completionAlertSeconds
        guard (1...60).contains(alertSeconds) else {
            throw DecodingError.dataCorruptedError(
                forKey: .completionAlertSeconds, in: values, debugDescription: "Expected 1–60 seconds."
            )
        }
        self.init(presetsMinutes: presets, defaultMinutes: selection, completionAlertSeconds: alertSeconds)
    }
}

package enum TimerPresetSelectionMotion: Equatable {
    case immediate
    case slide(duration: TimeInterval)
}

package func timerPresetSelectionMotion(reduceMotion: Bool) -> TimerPresetSelectionMotion {
    reduceMotion ? .immediate : .slide(duration: 0.18)
}

package func validatedTimerDeadline(timeIntervalSince1970: Double, now: Date) -> Date? {
    let deadline = Date(timeIntervalSince1970: timeIntervalSince1970)
    let remaining = deadline.timeIntervalSince(now)
    guard remaining.isFinite,
          remaining <= TimeInterval(countdownTimerMaximumMinutes * 60) else { return nil }
    return deadline
}

package func timerCrossedDeadline(previousNow: Date, currentNow: Date, deadline: Date) -> Bool {
    previousNow < deadline && currentNow >= deadline
}

@MainActor
final class CountdownTimer: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(remainingSeconds: Int)
        case finished
    }

    static let deadlineKey = "timer.deadline"
    @Published private(set) var deadline: Date?
    @Published private(set) var now: Date

    let configuration: TimerConfiguration
    private let defaults: UserDefaults
    private var ticker: AnyCancellable?
    private let completionSubject = PassthroughSubject<Void, Never>()

    init(defaults: UserDefaults = .standard, configuration: TimerConfiguration = .standard) {
        self.defaults = defaults
        self.configuration = configuration
        now = Date()
        let storedValue = defaults.object(forKey: Self.deadlineKey)
        let storedDeadline = (storedValue as? Double).flatMap {
            validatedTimerDeadline(timeIntervalSince1970: $0, now: now)
        }
        deadline = storedDeadline
        let discardedInvalidDeadline = storedValue != nil && storedDeadline == nil

        ticker = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] currentDate in
                self?.refresh(at: currentDate)
            }

        if discardedInvalidDeadline {
            defaults.removeObject(forKey: Self.deadlineKey)
            DiagnosticLog.shared.record("timer.invalid-deadline-cleared")
        }
    }

    var completionPublisher: AnyPublisher<Void, Never> {
        completionSubject.eraseToAnyPublisher()
    }

    var phase: Phase {
        guard let deadline else { return .idle }
        let interval = deadline.timeIntervalSince(now)
        guard interval > 0 else { return .finished }
        let bounded = min(ceil(interval), Double(countdownTimerMaximumMinutes * 60))
        return .running(remainingSeconds: Int(bounded))
    }

    var statusTitle: String? {
        switch phase {
        case .idle:
            return nil
        case let .running(remainingSeconds):
            return countdownTimerLabel(remainingSeconds)
        case .finished:
            return ""
        }
    }

    var statusToolTip: String? {
        switch phase {
        case .idle:
            return nil
        case let .running(remainingSeconds):
            return AppText.string("timer.status", "\(countdownTimerLabel(remainingSeconds))")
        case .finished:
            return AppText.string("timer.finished")
        }
    }

    func start(minutes: Int) {
        guard configuration.presetsMinutes.contains(minutes) else { return }
        let startedAt = Date()
        let newDeadline = startedAt.addingTimeInterval(TimeInterval(minutes) * 60)
        now = startedAt
        deadline = newDeadline
        defaults.set(newDeadline.timeIntervalSince1970, forKey: Self.deadlineKey)
        DiagnosticLog.shared.record("timer.start minutes=\(minutes)")
    }

    func delete() {
        deadline = nil
        now = Date()
        defaults.removeObject(forKey: Self.deadlineKey)
        DiagnosticLog.shared.record("timer.delete")
    }

    private func refresh(at currentDate: Date) {
        guard let deadline else { return }
        let previousNow = now
        if currentDate < deadline || previousNow < deadline {
            now = currentDate
        }
        if timerCrossedDeadline(previousNow: previousNow, currentNow: currentDate, deadline: deadline) {
            DiagnosticLog.shared.record("timer.finished")
            completionSubject.send()
        }
    }
}

package func countdownTimerLabel(_ totalSeconds: Int) -> String {
    let seconds = max(0, totalSeconds)
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    let remainder = seconds % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, remainder)
    }
    return String(format: "%d:%02d", minutes, remainder)
}

struct CountdownManagerRootView: View {
    let timer: CountdownTimer
    let store: Store
    let updates: ApplicationUpdates
    let editorSession: EventEditorSession
    let keepAwake: KeepAwakeController
    let weather: WeatherController
    var showDesktop: () -> Void = {}
    var showMoneyDesktop: (Day?) -> Void = { _ in }
    var moneyHandoff: MoneyHandoff?
    var showWhatsNew: () -> Void = {}
    @ObservedObject var accessibilitySettings: AuroraAccessibilitySettings
    @ObservedObject var visualEnvironment: UISmokeVisualEnvironment
    @ObservedObject var appPreferences: ApplicationPreferences
    var onboarding: OnboardingSession = .inactive
    @Environment(\.colorScheme) private var systemColorScheme

    var body: some View {
        VStack(spacing: 0) {
            PanelTimerHeader(timer: timer, onboarding: onboarding)
            ManagerView(store: store, updates: updates, editorSession: editorSession, keepAwake: keepAwake,
                        weather: weather, diagnosticsContext: makeDiagnosticsContext, showDesktop: showDesktop,
                        showMoneyDesktop: showMoneyDesktop, moneyHandoff: moneyHandoff,
                        showWhatsNew: showWhatsNew, onboarding: onboarding)
        }
        .frame(width: 390, height: 600)
        .background(AuroraPanelCanvas())
        .environmentObject(accessibilitySettings)
        .environment(\.countdownPalette, accessibilitySettings.palette.mini.withContrast(accessibilitySettings.prefersHighContrast))
        .environmentObject(appPreferences)
        .environment(\.locale, appPreferences.language.locale)
        .environment(\.colorScheme,
                     appPreferences.colorScheme(overriding: visualEnvironment.colorSchemeOverride) ?? systemColorScheme)
    }

    private func makeDiagnosticsContext() -> DiagnosticExportContext {
        makeDiagnosticExportContext(timer: timer, updates: updates, weather: weather)
    }
}

private struct PanelTimerHeader: View {
    @ObservedObject var timer: CountdownTimer
    @ObservedObject var onboarding: OnboardingSession

    var body: some View {
        VStack(spacing: 0) {
            CountdownTimerStrip(timer: timer, onboarding: onboarding)
            if timer.phase == .idle, onboarding.tip(on: .panel) == .timer {
                OnboardingHintView(kind: .timer, controlPrefix: "panel.onboarding.tip.timer",
                                   alignment: .trailing, pointerInset: 15) {
                    onboarding.dismissTip(.timer)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
    }
}

@MainActor
func makeDiagnosticExportContext(
    timer: CountdownTimer, updates: ApplicationUpdates, weather: WeatherController
) -> DiagnosticExportContext {
    let phase: DiagnosticTimerPhase
    switch timer.phase {
    case .idle: phase = .idle
    case .running: phase = .running
    case .finished: phase = .finished
    }
    return DiagnosticExportContext(
        timerPhase: phase, updaterAvailable: updates.isAvailable, updaterCanCheck: updates.canCheckForUpdates,
        updaterInstalling: updates.isInstallingUpdate, updaterDeferred: updates.isInstallationDeferred,
        updaterPresenting: updates.isPresentingUpdateUI, weatherSnapshot: weather.diagnosticSnapshotSummary()
    )
}

enum CountdownTimerStripLayout {
    case panel
    case desktop
}

struct CountdownTimerStrip: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var timer: CountdownTimer
    let layout: CountdownTimerStripLayout
    @ObservedObject var onboarding: OnboardingSession
    @State private var selectedMinutes: Int
    @FocusState private var countdownFocused: Bool
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    @MainActor
    init(timer: CountdownTimer, layout: CountdownTimerStripLayout = .panel, onboarding: OnboardingSession? = nil) {
        self.timer = timer
        self.layout = layout
        self.onboarding = onboarding ?? .inactive
        _selectedMinutes = State(initialValue: timer.configuration.defaultMinutes)
    }

    private var controlPrefix: String { layout == .desktop ? "desktop.timer" : "timer" }

    private var wantsCountdownFocus: Bool { onboarding.timerFocusRequest == .countdown }

    private var presetFocusRequest: UUID? {
        guard case let .presets(request)? = onboarding.timerFocusRequest else { return nil }
        return request
    }

    var body: some View {
        HStack(spacing: 8) {
            timerIcon

            switch timer.phase {
            case .idle:
                idleControls
            case let .running(remainingSeconds):
                Text(countdownTimerLabel(remainingSeconds))
                    .font(.system(size: 23, weight: .semibold))
                    .monospacedDigit()
                    .animation(
                        accessibilitySettings.prefersReducedMotion ? nil : .easeOut(duration: 0.1),
                        value: remainingSeconds
                    )
                    .focusable(wantsCountdownFocus)
                    .focused($countdownFocused)
                    .auroraKeyboardFocusEffect(wantsCountdownFocus && countdownFocused)
                    .accessibilityIdentifier(controlPrefix + ".running")
                    .uiSmokeControl(id: controlPrefix + ".running", value: { countdownTimerLabel(remainingSeconds) })
                if layout == .panel { Spacer() }
                deleteButton
                if layout == .desktop { Spacer() }
            case .finished:
                Text(AppText.string("timer.finished"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(
                        palette.finishedColor(
                            for: colorScheme,
                            highContrast: accessibilitySettings.prefersHighContrast
                        )
                    )
                    .focusable(wantsCountdownFocus)
                    .focused($countdownFocused)
                    .auroraKeyboardFocusEffect(wantsCountdownFocus && countdownFocused)
                    .accessibilityIdentifier(controlPrefix + ".finished")
                    .uiSmokeControl(id: controlPrefix + ".finished")
                if layout == .panel { Spacer() }
                deleteButton
                if layout == .desktop { Spacer() }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 60)
        .background(AuroraTimerBackground(appearance: auroraAppearance))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(controlPrefix)
        .uiSmokeControl(id: controlPrefix)
        .onChange(of: onboarding.timerFocusRequest) { request in
            if case .presets? = request, timer.phase != .idle {
                onboarding.showExistingTimer()
            }
        }
        .task(id: wantsCountdownFocus) {
            guard wantsCountdownFocus else {
                countdownFocused = false
                return
            }
            // Focus the new label for an explicit request. Expiry alone must not move focus.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            guard !Task.isCancelled else { return }
            countdownFocused = true
        }
    }

    private var auroraAppearance: AuroraTimerAppearance {
        switch timer.phase {
        case .idle:
            .idle
        case .running:
            .running
        case .finished:
            .finished
        }
    }

    @ViewBuilder
    private var timerIcon: some View {
        if timer.phase == .idle {
            Image(systemName: "clock")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .frame(width: 20)
                .accessibilityHidden(true)
        } else {
            Text("⏰")
                .font(.system(size: 20))
                .fixedSize()
                .frame(width: 20)
                .accessibilityHidden(true)
        }
    }

    private var idleControls: some View {
        HStack(spacing: 8) {
            AuroraTimerPresetSelector(
                presets: timer.configuration.presetsMinutes,
                selection: $selectedMinutes,
                controlIDPrefix: controlPrefix + ".duration",
                focusRequest: presetFocusRequest,
                onboardingHint: onboarding.tip(on: .panel) == .timer ? OnboardingHintKind.timer.message : nil,
                releaseFocus: onboarding.releaseRestoredTimerFocus
            )
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier(controlPrefix + ".duration")
            .uiSmokeControl(id: controlPrefix + ".duration", value: { String(selectedMinutes) })

            Button(action: startTimer) {
                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.color("timer.start_button.text", for: colorScheme, highContrast: palette.highContrast,
                                                   fallback: palette.onAccent(for: colorScheme, highContrast: palette.highContrast)))
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(palette.color("timer.start_button.background", for: colorScheme,
                                                highContrast: palette.highContrast,
                                                fallback: palette.accent(for: colorScheme, highContrast: palette.highContrast)))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(AppText.string("timer.start"))
            .accessibilityLabel(AppText.string("timer.startAccessibility"))
            .accessibilityHint(onboarding.tip(on: .panel) == .timer ? OnboardingHintKind.timer.message : "")
            .accessibilityIdentifier(controlPrefix + ".start")
            .uiSmokeControl(id: controlPrefix + ".start", action: startTimer)
        }
    }

    private func startTimer() {
        timer.start(minutes: selectedMinutes)
        onboarding.timerStarted()
    }

    private func deleteTimer() {
        timer.delete()
        onboarding.timerDeleted()
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: deleteTimer) {
            Image(systemName: "trash")
                .font(.system(size: 14))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(AppText.string("timer.remove"))
        .accessibilityLabel(AppText.string("timer.remove"))
        .accessibilityIdentifier(controlPrefix + ".delete")
        .uiSmokeControl(id: controlPrefix + ".delete", action: deleteTimer)
    }
}
