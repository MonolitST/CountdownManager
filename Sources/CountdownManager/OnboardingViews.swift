import AppKit
import CountdownCore
import SwiftUI

private func onboardingWindowIsKey(onDesktop: Bool) -> Bool {
    NSApp.keyWindow?.identifier?.rawValue == (onDesktop ? "desktop.window" : "main.panel")
}

extension View {
    func onboardingHelpButtonFocus(_ focus: FocusState<Bool>.Binding, onDesktop: Bool,
                                   activate: @escaping () -> Void) -> some View {
        modifier(OnboardingHelpButtonFocus(focus: focus, onDesktop: onDesktop, activate: activate))
    }

    @ViewBuilder
    func keyboardFocusableAction(when enabled: Bool = true, focused: Bool = false,
                                 activate: @escaping () -> Void) -> some View {
        if !enabled {
            self
        } else if #available(macOS 14.0, *) {
            focusable(interactions: [.activate, .edit])
                .onKeyPress(phases: [.down, .repeat]) { press in
                    guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
                          press.key == .space || press.key == .return else { return .ignored }
                    if press.phase == .down { activate() }
                    return .handled
                }
                .auroraKeyboardFocusEffect(focused)
        } else {
            focusable()
        }
    }

    @ViewBuilder
    func onboardingLessonFocus(
        when isLessonTarget: Bool, selection: FocusState<UUID?>.Binding,
        equals id: UUID, activate: @escaping () -> Void
    ) -> some View {
        if isLessonTarget {
            keyboardFocusableAction(focused: selection.wrappedValue == id, activate: activate)
                .focused(selection, equals: id)
        } else {
            self
        }
    }

    fileprivate func onboardingNativeButtonFocus() -> some View {
        modifier(OnboardingNativeButtonFocus())
    }

    @ViewBuilder
    func auroraKeyboardFocusEffect(_ focused: Bool) -> some View {
        if #available(macOS 14.0, *) {
            modifier(AuroraKeyboardFocusHighlight(focused: focused))
                .focusEffectDisabled()
        } else {
            self
        }
    }
}

private struct OnboardingNativeButtonFocus: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .auroraKeyboardFocusEffect(focused)
    }
}

private struct OnboardingHelpButtonFocus: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let onDesktop: Bool
    let activate: () -> Void
    @State private var showsFocus = false

    func body(content: Content) -> some View {
        let controlID = onDesktop ? "desktop.onboarding.help" : "panel.onboarding.help"
        let highlightsFocus = focus.wrappedValue && showsFocus
        content
            .keyboardFocusableAction(focused: highlightsFocus, activate: activate)
            .focused(focus)
            .onChange(of: focus.wrappedValue) { focused in
                showsFocus = focused && NSApp.currentEvent?.type == .keyDown
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
                let identifier = (notification.object as? NSWindow)?.identifier?.rawValue
                if identifier == (onDesktop ? "desktop.window" : "main.panel") { showsFocus = false }
            }
            .accessibilityIdentifier(controlID)
            .uiSmokeControl(id: controlID, action: activate, value: { highlightsFocus ? "keyboard-focus" : "neutral" })
    }
}

private struct AuroraKeyboardFocusHighlight: ViewModifier {
    @Environment(\.countdownPalette) private var palette
    let focused: Bool
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.overlay {
            if focused && isEnabled {
                RoundedRectangle(cornerRadius: AuroraInstrument.inputCornerRadius)
                    .fill(palette.accentSurface(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

enum OnboardingAction: String, CaseIterable, Hashable {
    case countdown, record, money, timer

    var title: String {
        switch self {
        case .countdown: AppText.string("onboarding.action.countdown")
        case .record: AppText.string("onboarding.action.record")
        case .money: AppText.string("onboarding.action.money")
        case .timer: AppText.string("onboarding.action.timer")
        }
    }

    func subtitle(onDesktop: Bool) -> String? {
        switch self {
        case .countdown: AppText.string("onboarding.action.countdownDetail")
        case .record: AppText.string("onboarding.action.recordDetail")
        case .money: AppText.string("onboarding.action.moneyDetail")
        case .timer: onDesktop ? AppText.string("onboarding.action.timerDetail") : nil
        }
    }

    func isEnabled(in actions: Set<Self>?, canRecordMoney: Bool) -> Bool {
        actions?.contains(self) != false && (self != .money || canRecordMoney)
    }
}

struct OnboardingFirstStepFocusRequest: Equatable {
    let action: OnboardingAction
    private let id = UUID()

    init(action: OnboardingAction) {
        self.action = action
    }
}

struct OnboardingEditorReturn {
    let section: PlannerSection
    let firstStep: OnboardingAction?
}

enum OnboardingHintKind: String, Hashable {
    case favorite, checklist, timer

    var message: String {
        switch self {
        case .favorite: AppText.string("onboarding.hint.favorite")
        case .checklist: AppText.string("onboarding.hint.checklist")
        case .timer: AppText.string("onboarding.hint.timer")
        }
    }
}

struct OnboardingFirstStepsView: View {
    @Environment(\.countdownPalette) private var palette
    let onDesktop: Bool
    @ObservedObject var money: MoneyStore
    let isActive: Bool
    var isReplay = false
    var enabledActions: Set<OnboardingAction>?
    @Binding var focusRequest: OnboardingFirstStepFocusRequest?
    let choose: (OnboardingAction) -> Void
    let dismiss: () -> Void
    @FocusState private var focusedAction: OnboardingAction?
    @State private var isVisible = false
    @Environment(\.colorScheme) private var colorScheme

    private var prefix: String { onDesktop ? "desktop.onboarding.firstSteps" : "panel.onboarding.firstSteps" }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                choices.frame(minHeight: geometry.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(prefix)
        .uiSmokeControl(id: prefix)
        .uiSmokeControl(id: "\(prefix).focus", value: { focusedAction?.rawValue ?? "none" })
        .onAppear {
            isVisible = isActive
            restoreFocusWhenKey()
        }
        .onChange(of: isActive) { active in
            isVisible = active
            restoreFocusWhenKey()
        }
        .onChange(of: focusRequest) { _ in restoreFocusWhenKey() }
        .onChange(of: enabledActions) { _ in restoreFocusWhenKey() }
        .onChange(of: money.canMutate) { _ in restoreFocusWhenKey() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            restoreFocusWhenKey()
        }
        .onDisappear { isVisible = false }
    }

    private func restoreFocusWhenKey() {
        guard isVisible, let request = focusRequest,
              request.action.isEnabled(in: enabledActions, canRecordMoney: money.canMutate),
              onboardingWindowIsKey(onDesktop: onDesktop) else { return }
        DispatchQueue.main.async {
            guard isVisible, focusRequest == request,
                  request.action.isEnabled(in: enabledActions, canRecordMoney: money.canMutate),
                  onboardingWindowIsKey(onDesktop: onDesktop) else { return }
            focusedAction = request.action
            focusRequest = nil
        }
    }

    private var choices: some View {
        VStack(spacing: 8) {
            Text(AppText.string("onboarding.firstSteps.title"))
                .font(.custom("Georgia", size: 24))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            ForEach(OnboardingAction.allCases, id: \.self, content: actionButton)
            Button(isReplay ? AppText.string("onboarding.done") : AppText.string("onboarding.skip"), action: dismiss)
                .buttonStyle(.borderless)
                .onboardingNativeButtonFocus()
                .accessibilityIdentifier("\(prefix).dismiss")
                .uiSmokeControl(id: "\(prefix).dismiss", action: dismiss)
        }
        .frame(maxWidth: 286)
        .padding(16)
        .frame(maxWidth: .infinity)
    }

    private func actionButton(_ action: OnboardingAction) -> some View {
        let activate = {
            guard action.isEnabled(in: enabledActions, canRecordMoney: money.canMutate) else { return }
            choose(action)
        }
        return Button(action: activate) {
            VStack(alignment: .leading, spacing: 3) {
                Text(action.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.ink(for: colorScheme))
                if let subtitle = action.subtitle(onDesktop: onDesktop) {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(OnboardingChoiceButtonStyle())
        .keyboardFocusableAction(focused: focusedAction == action, activate: activate)
        .focused($focusedAction, equals: action)
        .accessibilityIdentifier("\(prefix).\(action.rawValue)")
        .uiSmokeControl(id: "\(prefix).\(action.rawValue)", action: activate)
        .disabled(!action.isEnabled(in: enabledActions, canRecordMoney: money.canMutate))
    }
}

private struct OnboardingChoiceButtonStyle: ButtonStyle {
    @Environment(\.countdownPalette) private var palette
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let highContrast = accessibilitySettings.prefersHighContrast
        let shape = RoundedRectangle(cornerRadius: AuroraInstrument.controlCornerRadius)
        let border = palette.stroke(for: colorScheme, highContrast: highContrast)
        return configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 36)
            .background(palette.surface(for: colorScheme, elevated: configuration.isPressed,
                                                 highContrast: highContrast), in: shape)
            .overlay {
                if configuration.isPressed {
                    shape.fill(palette.accentSurface(for: colorScheme, highContrast: highContrast))
                        .allowsHitTesting(false)
                }
            }
            .overlay { shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.55)
    }
}

struct OnboardingHintView: View {
    @Environment(\.countdownPalette) private var palette
    let kind: OnboardingHintKind
    let controlPrefix: String
    var alignment = HorizontalAlignment.leading
    var pointerInset: CGFloat = 10
    let dismiss: () -> Void
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    private var hintSurface: Color {
        palette.accentSurface(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
    }

    var body: some View {
        VStack(spacing: 0) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 6))
                path.addLine(to: CGPoint(x: 6, y: 0))
                path.addLine(to: CGPoint(x: 12, y: 6))
                path.closeSubpath()
            }
            .fill(hintSurface)
            .frame(width: 12, height: 6)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .padding(.horizontal, pointerInset)
            .accessibilityHidden(true)
            message
        }
    }

    private var message: some View {
        let shape = RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
        return HStack(alignment: .center, spacing: 8) {
            Text(kind.message)
                .font(.system(size: 12))
                .foregroundStyle(palette.ink(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("\(controlPrefix).message")
                .uiSmokeControl(id: "\(controlPrefix).message", value: { kind.message })
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .onboardingNativeButtonFocus()
            .foregroundStyle(palette.secondaryInk(for: colorScheme))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(AppText.string("onboarding.hint.dismiss"))
            .help(AppText.string("onboarding.hint.dismiss"))
            .accessibilityIdentifier("\(controlPrefix).dismiss")
            .uiSmokeControl(id: "\(controlPrefix).dismiss", action: dismiss)
        }
        .padding(.leading, 10)
        .padding([.vertical, .trailing], 5)
        .background(hintSurface, in: shape)
    }
}

enum OnboardingHelpTopic: String, CaseIterable, Hashable {
    case timer, countdown, record, switchWindow, attachment, retention, money, moneyChart, moneyReport

    var title: String {
        switch self {
        case .timer: AppText.string("onboarding.help.timer.title")
        case .countdown: AppText.string("onboarding.help.countdown.title")
        case .record: AppText.string("onboarding.help.record.title")
        case .switchWindow: AppText.string("onboarding.help.switchWindow.title")
        case .attachment: AppText.string("onboarding.help.attachment.title")
        case .retention: AppText.string("onboarding.help.retention.title")
        case .money: AppText.string("onboarding.help.money.title")
        case .moneyChart: AppText.string("onboarding.help.moneyChart.title")
        case .moneyReport: AppText.string("onboarding.help.moneyReport.title")
        }
    }

    var message: String {
        switch self {
        case .timer: AppText.string("onboarding.help.timer.message")
        case .countdown: AppText.string("onboarding.help.countdown.message")
        case .record: AppText.string("onboarding.help.record.message")
        case .switchWindow: AppText.string("onboarding.help.switchWindow.message")
        case .attachment: AppText.string("onboarding.help.attachment.message")
        case .retention: AppText.string("onboarding.help.retention.message")
        case .money: AppText.string("onboarding.help.money.message")
        case .moneyChart: AppText.string("onboarding.help.moneyChart.message")
        case .moneyReport: AppText.string("onboarding.help.moneyReport.message")
        }
    }

    private var keywords: String {
        switch self {
        case .timer: AppText.string("onboarding.help.timer.keywords")
        case .countdown: AppText.string("onboarding.help.countdown.keywords")
        case .record: AppText.string("onboarding.help.record.keywords")
        case .switchWindow: AppText.string("onboarding.help.switchWindow.keywords")
        case .attachment: AppText.string("onboarding.help.attachment.keywords")
        case .retention: AppText.string("onboarding.help.retention.keywords")
        case .money: AppText.string("onboarding.help.money.keywords")
        case .moneyChart: AppText.string("onboarding.help.moneyChart.keywords")
        case .moneyReport: AppText.string("onboarding.help.moneyReport.keywords")
        }
    }

    var action: OnboardingAction? {
        switch self {
        case .timer: .timer
        case .countdown: .countdown
        case .record: .record
        case .money: .money
        case .switchWindow, .attachment, .retention, .moneyChart, .moneyReport: nil
        }
    }

    var actionTitle: String {
        switch self {
        case .timer: AppText.string("onboarding.help.openTimer")
        case .countdown: AppText.string("event.add")
        case .record: AppText.string("record.create")
        case .money: AppText.string("money.add")
        case .switchWindow, .attachment, .retention, .moneyChart, .moneyReport: title
        }
    }

    static func ordered(for section: PlannerSection?) -> [Self] {
        let preferred: [Self]
        switch section {
        case .events: preferred = [.countdown, .attachment, .retention]
        case .records: preferred = [.record, .attachment]
        case .money: preferred = [.money, .moneyChart, .moneyReport]
        case nil: return allCases
        }
        return preferred + allCases.filter { !preferred.contains($0) }
    }

    func matches(_ terms: [Substring]) -> Bool {
        let text = "\(title) \(message) \(keywords)"
        return terms.allSatisfy { term in
            text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: AppText.language.locale) != nil
        }
    }
}

struct OnboardingHelpState {
    var query = ""
    var expandedTopics: Set<OnboardingHelpTopic> = []
    fileprivate var returnTopic: OnboardingHelpTopic?
    fileprivate var wantsSearchFocus = true
}

struct OnboardingHelpView: View {
    @Environment(\.countdownPalette) private var palette
    let onDesktop: Bool
    @ObservedObject var money: MoneyStore
    @Binding var state: OnboardingHelpState
    var isActive = true
    var enabledActions: Set<OnboardingAction>?
    let choose: (OnboardingAction) -> Void
    let showFirstSteps: () -> Void
    let dismiss: () -> Void
    var activeSection: PlannerSection?

    @FocusState private var searchFocused: Bool
    @FocusState private var focusedTopic: OnboardingHelpTopic?
    @State private var keyboardHighlightedTopic: OnboardingHelpTopic?
    @State private var focusPending = false
    @State private var actionFocusRequest: (topic: OnboardingHelpTopic, token: UUID)?
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    private var prefix: String { onDesktop ? "desktop.onboarding.help" : "panel.onboarding.help" }
    private var highlightedTopic: OnboardingHelpTopic? {
        isActive && focusedTopic == keyboardHighlightedTopic ? keyboardHighlightedTopic : nil
    }
    private var visibleTopics: [OnboardingHelpTopic] {
        let terms = state.query.split(whereSeparator: \.isWhitespace)
        let topics = OnboardingHelpTopic.ordered(for: activeSection)
        return terms.isEmpty ? topics : topics.filter { $0.matches(terms) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            searchBar
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if visibleTopics.isEmpty {
                        Text(AppText.string("onboarding.help.noResults"))
                            .foregroundStyle(palette.secondaryInk(for: colorScheme))
                            .accessibilityIdentifier("\(prefix).empty")
                            .uiSmokeControl(id: "\(prefix).empty")
                    } else {
                        ForEach(visibleTopics, id: \.self, content: topicRow)
                    }
                }
                .font(.system(size: 13))
                .frame(maxWidth: 580, alignment: .leading)
                .uiSmokeControl(id: "\(prefix).topics")
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .uiSmokeControl(id: "\(prefix).viewport")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AuroraPanelCanvas())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(prefix).content")
        .uiSmokeControl(id: "\(prefix).content")
        .uiSmokeControl(id: "\(prefix).focused-topic", value: { focusedTopic?.rawValue ?? "none" })
        .uiSmokeControl(id: "\(prefix).highlighted-topic", value: { highlightedTopic?.rawValue ?? "none" })
        .uiSmokeControl(id: "\(prefix).editor-return", value: { state.returnTopic?.rawValue ?? "none" })
        .onAppear { scheduleFocus(isActive) }
        .onChange(of: isActive, perform: scheduleFocus)
        .onChange(of: focusedTopic) { topic in
            keyboardHighlightedTopic = NSApp.currentEvent?.type == .keyDown ? topic : nil
        }
        .onChange(of: state.query) { _ in
            if state.returnTopic != nil || actionFocusRequest != nil { focusPending = false }
            actionFocusRequest = nil
            state.returnTopic = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            guard isActive, onboardingWindowIsKey(onDesktop: onDesktop) else { return }
            if let request = actionFocusRequest {
                // The native button can have missed its request while this window was inactive.
                actionFocusRequest = (request.topic, UUID())
            } else {
                restoreFocusWhenKey()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            let identifier = (notification.object as? NSWindow)?.identifier?.rawValue
            if identifier == (onDesktop ? "desktop.window" : "main.panel") { keyboardHighlightedTopic = nil }
        }
        .onDisappear {
            focusPending = false
            keyboardHighlightedTopic = nil
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if !onDesktop { backButton }
            Text(AppText.string("onboarding.help.title"))
                .font(.custom("Georgia", size: 21))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if onDesktop { backButton }
        }
        .padding(.horizontal, 16)
        .frame(height: 49)
    }

    private var backButton: some View {
        Button(action: dismiss) {
            Image(systemName: onDesktop ? "xmark" : "chevron.left")
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .onboardingNativeButtonFocus()
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel(onDesktop ? AppText.string("onboarding.help.close") : AppText.string("common.back"))
        .accessibilityIdentifier("\(prefix).dismiss")
        .uiSmokeControl(id: "\(prefix).dismiss", action: dismiss)
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchField
            Button(AppText.string("onboarding.help.firstSteps"), action: showFirstSteps)
                .auroraToolbarAction()
                .onboardingNativeButtonFocus()
                .accessibilityIdentifier("\(prefix).firstSteps")
                .uiSmokeControl(id: "\(prefix).firstSteps", action: showFirstSteps)
        }
        .padding(16)
        .frame(maxWidth: 612, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchField: some View {
        let shape = RoundedRectangle(cornerRadius: AuroraInstrument.inputCornerRadius)
        let highContrast = accessibilitySettings.prefersHighContrast
        let border = palette.stroke(for: colorScheme, highContrast: highContrast)
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .accessibilityHidden(true)
            TextField("", text: $state.query)
                .textFieldStyle(.plain)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 24)
                .overlay(alignment: .leading) {
                    if state.query.isEmpty {
                        Text(AppText.string("onboarding.help.search"))
                            .foregroundStyle(palette.secondaryInk(for: colorScheme))
                            .lineLimit(1)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .focused($searchFocused)
                .auroraKeyboardFocusEffect(false)
                .accessibilityLabel(AppText.string("onboarding.help.search"))
                .accessibilityIdentifier("\(prefix).search")
                .uiSmokeControl(id: "\(prefix).search", action: { searchFocused = true }, value: { state.query })
            Button(action: clearSearch) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onboardingNativeButtonFocus()
            .accessibilityLabel(AppText.string("common.clear"))
            .help(AppText.string("common.clear"))
            .accessibilityIdentifier("\(prefix).clear")
            .uiSmokeControl(id: "\(prefix).clear", action: clearSearch)
            .disabled(state.query.isEmpty)
            .opacity(state.query.isEmpty ? 0 : 1)
            .accessibilityHidden(state.query.isEmpty)
        }
        .padding(.leading, 8)
        .padding(.trailing, 3)
        .frame(minHeight: 30)
        .background {
            ZStack {
                shape.fill(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast))
                if searchFocused {
                    shape.fill(palette.accentSurface(for: colorScheme, highContrast: highContrast))
                }
            }
        }
        .overlay { shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false) }
    }

    private func topicRow(_ topic: OnboardingHelpTopic) -> some View {
        let id = "\(prefix).topic.\(topic.rawValue)"
        let isExpanded = state.expandedTopics.contains(topic)
        return VStack(alignment: .leading, spacing: 4) {
            Button { toggleTopic(topic) } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 11)
                        .accessibilityHidden(true)
                    Text(topic.title)
                        .fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                        .uiSmokeControl(id: "\(id).title")
                }
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(.interaction, Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardFocusableAction(focused: highlightedTopic == topic) { toggleTopic(topic, fromKeyboard: true) }
            .focused($focusedTopic, equals: topic)
            .accessibilityLabel(topic.title)
            .accessibilityValue(AppText.string(isExpanded ? "icon.expanded" : "icon.collapsed"))
            .accessibilityIdentifier(id)
            .uiSmokeControl(id: id, action: { toggleTopic(topic) }, value: { isExpanded ? "expanded" : "collapsed" })

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(topic.message)
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .uiSmokeControl(id: "\(id).answer")
                    if let action = topic.action {
                        OnboardingHelpActionButton(
                            title: topic.actionTitle,
                            controlID: "\(prefix).open.\(action.rawValue)",
                            focusToken: actionFocusRequest?.topic == topic ? actionFocusRequest?.token : nil,
                            activate: { openTopic(topic, action: action) },
                            finishFocusRequest: finishFocusRequest
                        )
                        .fixedSize()
                        .contentShape(.interaction, Rectangle())
                        .uiSmokeControl(id: "\(prefix).open.\(action.rawValue)", action: { openTopic(topic, action: action) })
                        .disabled(!action.isEnabled(in: enabledActions, canRecordMoney: money.canMutate))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 17)
            }
        }
    }

    private func toggleTopic(_ topic: OnboardingHelpTopic, fromKeyboard: Bool = false) {
        keyboardHighlightedTopic = fromKeyboard ? topic : nil
        if state.returnTopic != nil || actionFocusRequest != nil { focusPending = false }
        actionFocusRequest = nil
        state.returnTopic = nil
        if state.expandedTopics.remove(topic) == nil { state.expandedTopics.insert(topic) }
    }

    private func openTopic(_ topic: OnboardingHelpTopic, action: OnboardingAction) {
        guard action.isEnabled(in: enabledActions, canRecordMoney: money.canMutate) else { return }
        guard action != .timer else {
            choose(action)
            return
        }
        state.returnTopic = topic
        state.wantsSearchFocus = false
        actionFocusRequest = nil
        searchFocused = false
        choose(action)
    }

    private func scheduleFocus(_ active: Bool) {
        focusPending = active && (state.wantsSearchFocus || state.returnTopic != nil)
        if !active {
            actionFocusRequest = nil
            keyboardHighlightedTopic = nil
        }
        restoreFocusWhenKey()
    }

    private func finishFocusRequest(_ token: UUID) {
        if actionFocusRequest?.token == token { actionFocusRequest = nil }
    }

    private func restoreFocusWhenKey() {
        guard focusPending, onboardingWindowIsKey(onDesktop: onDesktop) else { return }
        DispatchQueue.main.async {
            guard focusPending, onboardingWindowIsKey(onDesktop: onDesktop) else { return }
            guard actionFocusRequest == nil else { return }
            if let topic = state.returnTopic, topic.action != nil,
               visibleTopics.contains(topic), state.expandedTopics.contains(topic) {
                focusPending = false
                searchFocused = false
                actionFocusRequest = (topic, UUID())
                state.returnTopic = nil
                state.wantsSearchFocus = false
            } else if state.wantsSearchFocus || state.returnTopic != nil {
                focusPending = false
                actionFocusRequest = nil
                state.returnTopic = nil
                state.wantsSearchFocus = false
                searchFocused = true
            }
        }
    }

    private func clearSearch() {
        actionFocusRequest = nil
        state.query = ""
        searchFocused = true
    }
}

private struct OnboardingHelpActionButton: NSViewRepresentable {
    @Environment(\.countdownPalette) private var palette
    let title: String
    let controlID: String
    let focusToken: UUID?
    let activate: () -> Void
    let finishFocusRequest: (UUID) -> Void
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(activate: activate) }

    func makeNSView(context: Context) -> HelpButton {
        let button = HelpButton(title: title, target: context.coordinator, action: #selector(Coordinator.performAction(_:)))
        button.bezelStyle = .rounded
        button.focusRingType = .none
        button.cell?.focusRingType = .none
        button.setAccessibilityIdentifier(controlID)
        let coordinator = context.coordinator
        button.didAttach = { [weak button, weak coordinator] in
            if let button { coordinator?.restoreFocus(on: button) }
        }
        return button
    }

    func updateNSView(_ button: HelpButton, context: Context) {
        button.title = title
        button.isEnabled = isEnabled
        button.keyboardFocusColor = NSColor(palette.accentSurface(
            for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast))
        let coordinator = context.coordinator
        coordinator.activate = activate
        coordinator.currentFocusToken = focusToken
        coordinator.finishFocusRequest = finishFocusRequest
        coordinator.restoreFocus(on: button)
    }

    @MainActor
    final class Coordinator: NSObject {
        var activate: () -> Void
        var currentFocusToken: UUID?
        var finishFocusRequest: ((UUID) -> Void)?
        private var scheduledFocusToken: UUID?

        init(activate: @escaping () -> Void) { self.activate = activate }

        func restoreFocus(on button: NSButton) {
            // Cancel can reveal Help before the native button is attached or the Store
            // finishes disposing of the draft. Complete only after the real focus handoff.
            guard let token = currentFocusToken, button.isEnabled, button.window?.isKeyWindow == true,
                  scheduledFocusToken != token else { return }
            scheduledFocusToken = token
            DispatchQueue.main.async { [weak self, weak button] in
                guard let self, self.scheduledFocusToken == token else { return }
                self.scheduledFocusToken = nil
                guard self.currentFocusToken == token, let button, button.isEnabled,
                      let window = button.window, window.isKeyWindow,
                      window.makeFirstResponder(button), window.firstResponder === button else { return }
                self.currentFocusToken = nil
                self.finishFocusRequest?(token)
            }
        }

        @objc func performAction(_ sender: NSButton) {
            sender.window?.makeFirstResponder(sender)
            activate()
        }
    }

    final class HelpButton: NSButton {
        var didAttach: (() -> Void)?
        var keyboardFocusColor: NSColor = .clear {
            didSet { if keyboardFocusColor != oldValue { needsDisplay = true } }
        }

        override var acceptsFirstResponder: Bool { isEnabled }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { didAttach?() }
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { needsDisplay = true }
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            let accepted = super.resignFirstResponder()
            if accepted { needsDisplay = true }
            return accepted
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard isEnabled, let window, window.isKeyWindow, window.firstResponder === self else { return }
            let highlight = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                         xRadius: AuroraInstrument.inputCornerRadius,
                                         yRadius: AuroraInstrument.inputCornerRadius)
            keyboardFocusColor.setFill()
            highlight.fill()
        }

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers.isEmpty, [0x31, 0x24, 0x4C].contains(Int(event.keyCode)) {
                if !event.isARepeat { performClick(nil) }
            } else {
                super.keyDown(with: event)
            }
        }
    }
}

struct OnboardingLaunchGuideView: View {
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    var hasVisibleStatusAnchor = true
    let openPanel: () -> Void
    let openDesktop: () -> Void
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    private var palette: WindowPalette {
        accessibilitySettings.palette.mini.withContrast(accessibilitySettings.prefersHighContrast)
    }

    private let prefix = "onboarding.launch"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(hasVisibleStatusAnchor ? AppText.string("onboarding.launch.title") : AppText.string("app.name"))
                    .font(.custom("Georgia", size: 21))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                Button(action: dismiss) {
                    Image(systemName: "xmark").frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .onboardingNativeButtonFocus()
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(AppText.string("onboarding.hint.dismiss"))
                .accessibilityIdentifier("\(prefix).dismiss")
                .uiSmokeControl(id: "\(prefix).dismiss", action: dismiss)
            }
            Text(hasVisibleStatusAnchor ? AppText.string("onboarding.launch.message") : AppText.string("onboarding.launch.fallback"))
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(prefix).message")
                .uiSmokeControl(id: "\(prefix).message")
            if hasVisibleStatusAnchor {
                launchButton(AppText.string("onboarding.launch.openPanel"), id: "panel", action: openPanel)
                    .auroraPrimaryAction()
                    .keyboardShortcut(.defaultAction)
                launchButton(AppText.string("app.menu.openMainWindow"), id: "desktop", action: openDesktop)
                    .auroraSecondaryAction()
            } else {
                launchButton(AppText.string("app.menu.openMainWindow"), id: "desktop", action: openDesktop)
                    .auroraPrimaryAction()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
        .background(AuroraPanelCanvas())
        .foregroundStyle(palette.ink(for: colorScheme))
        .environment(\.countdownPalette, palette)
    }

    private func launchButton(_ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(label).frame(maxWidth: .infinity) }
            .onboardingNativeButtonFocus()
            .accessibilityIdentifier("\(prefix).\(id)")
            .uiSmokeControl(id: "\(prefix).\(id)", action: action)
    }
}
