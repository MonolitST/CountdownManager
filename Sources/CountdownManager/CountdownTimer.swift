import AppKit
import Combine
import Foundation
import SwiftUI
import CountdownCore

package let countdownTimerPresetMinutes = [5, 10, 15, 30, 40, 60, 120]
package let countdownTimerMaximumMinutes = 120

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

    private let defaults: UserDefaults
    private var ticker: AnyCancellable?
    private let completionSubject = PassthroughSubject<Void, Never>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        guard countdownTimerPresetMinutes.contains(minutes) else { return }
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
    @ObservedObject var timer: CountdownTimer
    let layout: CountdownTimerStripLayout
    @ObservedObject var onboarding: OnboardingSession
    @State private var selectedMinutes = 30
    @FocusState private var countdownFocused: Bool
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    @MainActor
    init(timer: CountdownTimer, layout: CountdownTimerStripLayout = .panel, onboarding: OnboardingSession? = nil) {
        self.timer = timer
        self.layout = layout
        self.onboarding = onboarding ?? .inactive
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
                        AuroraInstrument.finishedColor(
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
                .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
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
                presets: countdownTimerPresetMinutes,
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
                    .foregroundStyle(colorScheme == .dark ? AuroraInstrument.canvas(for: colorScheme) : .white)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(AuroraInstrument.accent(
                                for: colorScheme,
                                highContrast: accessibilitySettings.prefersHighContrast
                            ))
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
                .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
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
