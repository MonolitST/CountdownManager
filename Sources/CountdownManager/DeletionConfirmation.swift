import AppKit
import CountdownCore
import SwiftUI

enum DeletionConfirmationFocus: Hashable {
    case trigger, desktopTrigger, cancel, save

    @MainActor static var keyboardEventIsCurrent: Bool { NSApp.currentEvent?.type == .keyDown }
}

extension View {
    @ViewBuilder
    func deletionConfirmationFocus(_ focus: FocusState<DeletionConfirmationFocus?>.Binding,
                                   equals target: DeletionConfirmationFocus, showsEffect: Binding<Bool>,
                                   activate: @escaping () -> Void) -> some View {
        if #available(macOS 14.0, *) {
            focusable(interactions: target == .desktopTrigger ? .activate : [.activate, .edit])
                .focused(focus, equals: target)
                .focusEffectDisabled(!showsEffect.wrappedValue)
                .onChange(of: focus.wrappedValue == target) { focused in
                    if focused && DeletionConfirmationFocus.keyboardEventIsCurrent { showsEffect.wrappedValue = true }
                }
                .onKeyPress(phases: .down) { press in
                    showsEffect.wrappedValue = true
                    guard press.key == .space else { return .ignored }
                    activate()
                    return .handled
                }
        } else {
            focusable().focused(focus, equals: target)
        }
    }
}

enum DeletionConfirmationPhase: Equatable {
    case closed
    case revealing(UUID)
    case ready(UUID)

    var requestID: UUID? {
        switch self {
        case .closed: nil
        case let .revealing(id), let .ready(id): id
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

struct DeletionConfirmation: View {
    @Environment(\.countdownPalette) private var palette
    enum Kind {
        case event, record, money
    }

    let kind: Kind
    let name: String
    let controlPrefix: String
    let requestID: UUID?
    var focus: FocusState<DeletionConfirmationFocus?>.Binding
    var showsFocusEffect: Binding<Bool>
    var warningOverride: String?
    var explanationValue: String?
    var confirmDisabled = false
    let cancel: (UUID) -> Void
    let confirm: (UUID) -> Void

    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    private var destructiveColor: Color {
        palette.color("deletion.color", for: colorScheme, highContrast: palette.highContrast,
                      fallback: palette.destructive(for: colorScheme, highContrast: palette.highContrast))
    }

    private var title: String {
        switch kind {
        case .event: AppText.string("deletion.confirmEvent", name)
        case .record: AppText.string("deletion.confirmRecord", name)
        case .money: AppText.string("money.confirmDelete", name)
        }
    }

    private var message: String {
        if let warningOverride { return warningOverride }
        switch kind {
        case .event: return AppText.string("deletion.eventWarning")
        case .record: return AppText.string("deletion.recordWarning")
        case .money: return AppText.string("money.deleteWarning", name)
        }
    }

    private var confirmTitle: String {
        switch kind {
        case .event: AppText.string("event.delete")
        case .record: AppText.string("record.delete")
        case .money: AppText.string("money.delete")
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
        let highContrast = accessibilitySettings.prefersHighContrast
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(destructiveColor)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.ink(for: colorScheme))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(title)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("\(controlPrefix).title")
                        .uiSmokeControl(id: "\(controlPrefix).title", value: { title })
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("\(controlPrefix).explanation")
                        .uiSmokeControl(id: "\(controlPrefix).explanation", value: { explanationValue ?? message })
                }
            }
            actions
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(destructiveColor.opacity(palette.opacity(
            "deletion.background_opacity", for: colorScheme, highContrast: highContrast, fallback: 0.08
        )), in: shape)
        .overlay {
            let alpha = palette.opacity(
                "deletion.border_opacity", for: colorScheme, highContrast: highContrast, fallback: highContrast ? 1 : 0.52
            )
            shape.strokeBorder(destructiveColor.opacity(alpha), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .task(id: isEnabled ? requestID : nil) {
            guard isEnabled, requestID != nil else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus.wrappedValue = .cancel
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(AppText.string("deletion.cancel"), action: cancelPrompt)
                .deletionConfirmationFocus(focus, equals: .cancel, showsEffect: showsFocusEffect, activate: cancelPrompt)
                .accessibilityIdentifier("\(controlPrefix).cancel")
                .uiSmokeControl(id: "\(controlPrefix).cancel", action: cancelPrompt)
            Button(role: .destructive, action: confirmPrompt) {
                Text(confirmTitle)
                    .foregroundStyle(palette.ink(for: colorScheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(destructiveColor, lineWidth: accessibilitySettings.prefersHighContrast ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .accessibilityIdentifier("\(controlPrefix).confirm")
            .uiSmokeControl(id: "\(controlPrefix).confirm", action: confirmPrompt)
            .disabled(confirmDisabled)
        }
        .id(requestID)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .font(.system(size: 12, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func cancelPrompt() {
        if let requestID { cancel(requestID) }
    }

    private func confirmPrompt() {
        if let requestID { confirm(requestID) }
    }
}

struct DeletionConfirmationDisclosure<Content: View>: View {
    let phase: DeletionConfirmationPhase
    var onRevealed: (UUID) -> Void
    @ViewBuilder let content: () -> Content

    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    var body: some View {
        let reduceMotion = accessibilitySettings.prefersReducedMotion
        let isPresented = phase != .closed
        AnimatedDeletionDisclosure(
            fraction: isPresented ? 1 : 0,
            phase: phase, reduceMotion: reduceMotion, onRevealed: onRevealed, content: content
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isPresented)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}

private struct AnimatedDeletionDisclosure<Content: View>: View, Animatable {
    var fraction: CGFloat
    let phase: DeletionConfirmationPhase
    let reduceMotion: Bool
    let onRevealed: (UUID) -> Void
    @ViewBuilder let content: () -> Content

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        let isPresented = phase != .closed
        let revealedFraction = reduceMotion ? (isPresented ? 1.0 : 0.0) : min(max(fraction, 0), 1)
        let isFullyVisible = isPresented && revealedFraction == 1
        let isInteractive = isFullyVisible && phase.isReady
        let revealedRequest: UUID? = if isFullyVisible, case let .revealing(id) = phase { id } else { nil }
        // Keep pointer and accessibility actions unavailable until the layout exposes the full card.
        DeletionDisclosureLayout(revealedFraction: revealedFraction) {
            content().opacity(revealedFraction)
        }
        .clipped()
        .contentShape(Rectangle())
        .disabled(!isInteractive)
        .allowsHitTesting(isInteractive)
        .accessibilityHidden(!isInteractive)
        .task(id: revealedRequest) {
            guard let revealedRequest, !Task.isCancelled else { return }
            onRevealed(revealedRequest)
        }
    }
}

private struct DeletionDisclosureLayout: Layout {
    let revealedFraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let card = subviews.first else { return .zero }
        let size = card.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * revealedFraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading,
                             proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
