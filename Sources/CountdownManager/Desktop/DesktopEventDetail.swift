import AppKit
import CountdownCore
import SwiftUI

private extension VerticalAlignment {
    enum ChecklistFirstLineCenter: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    static let checklistFirstLineCenter = VerticalAlignment(ChecklistFirstLineCenter.self)
}

struct DesktopEventDetail: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var store: Store
    @ObservedObject var editorSession: EventEditorSession
    let item: Countdown
    let today: Day
    let primaryID: UUID?
    @ObservedObject var weather: WeatherController
    let search: DesktopEventSearch
    let canMutate: Bool
    let canBeginTransfer: () -> Bool
    let edit: () -> Void
    let copy: () -> Void
    let toggleFavorite: () -> Void
    let delete: () -> Void
    let toggleSubtask: (UUID) -> Void
    let openLink: (EventLink) -> Void
    let openAttachment: (EventAttachment) -> Void
    let attachmentThumbnailURL: @MainActor (EventAttachment) async -> URL?
    let showAttachments: () -> Void
    let attachmentEntryFocus: FocusState<DesktopAttachmentEntry?>.Binding
    @ObservedObject var onboarding: OnboardingSession = .inactive
    @FocusState private var onboardingFavoriteFocus: UUID?
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    private var showsFavoriteTip: Bool {
        canMutate && !presentation.isPrimary && onboarding.tip(on: .desktop) == .favorite(item.id)
    }

    private var presentation: CountdownRowPresentation {
        CountdownRowPresentation(item: item, today: today, primaryID: primaryID)
    }

    private var searchColor: Color {
        palette.accent(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
    }

    var body: some View {
        DesktopSavedDetail(
            owner: SavedMaterialOwner(item), note: presentation.note, search: search,
            heading: presentation.isPrimary ? AppText.string("desktop.detail.favoriteHeading")
                : AppText.string("desktop.detail.selectionHeading"),
            canMutate: canMutate, editorPresented: editorSession.desktopIsPresented,
            delete: delete, openLink: openLink, openAttachment: openAttachment,
            attachmentThumbnailURL: attachmentThumbnailURL, showAttachments: showAttachments,
            attachmentEntryFocus: attachmentEntryFocus,
            favoriteTipDismiss: showsFavoriteTip ? dismissFavoriteTip : nil,
            actions: eventActions, identity: { eventIdentity }, checklist: { checklist }
        )
        .onAppear {
            if showsFavoriteTip { onboardingFavoriteFocus = item.id }
        }
        .onChange(of: showsFavoriteTip) { visible in
            onboardingFavoriteFocus = visible ? item.id : nil
        }
    }

    private func dismissFavoriteTip() {
        onboarding.dismissTip(.favorite(item.id))
    }

    @ViewBuilder
    private func eventActions(
        confirmingDeletion: Bool, focus: FocusState<DeletionConfirmationFocus?>.Binding,
        showsFocusEffect: Binding<Bool>,
        requestDeletion: @escaping () -> Void
    ) -> some View {
        AuroraSymbolAction(symbolName: presentation.isPrimary ? "star.fill" : "star",
            surface: .desktopDetail, tone: presentation.isPrimary ? .accent : .ink,
            accessibilityLabel: presentation.isPrimary ? AppText.string("event.unfavorite") : AppText.string("event.favorite"),
            action: toggleFavorite)
        .help(presentation.isPrimary ? AppText.string("event.unfavorite") : AppText.string("event.favorite"))
        .accessibilityHint(showsFavoriteTip ? OnboardingHintKind.favorite.message : "")
        .onboardingLessonFocus(when: showsFavoriteTip, selection: $onboardingFavoriteFocus,
                               equals: item.id, activate: toggleFavorite)
        .accessibilityIdentifier("desktop.favorite.\(item.id.uuidString)")
        .uiSmokeControl(id: "desktop.favorite.\(item.id.uuidString)", action: toggleFavorite,
                        value: { presentation.isPrimary ? "on" : "off" })
        .fixedSize()
        .disabled(!canMutate)
        AuroraSymbolAction(symbolName: "pencil", surface: .desktopDetail, tone: .ink,
            accessibilityLabel: AppText.string("event.edit"), action: edit)
            .fixedSize()
            .help(AppText.string("desktop.detail.editHelp"))
            .accessibilityIdentifier("desktop.detail.edit")
            .uiSmokeControl(id: "desktop.detail.edit", action: edit)
            .disabled(!canMutate)
        AuroraSymbolAction(symbolName: "doc.on.doc", surface: .desktopDetail, tone: .ink,
            accessibilityLabel: AppText.string("desktop.detail.copy"), action: copy)
            .fixedSize()
            .help(AppText.string("event.copy"))
            .accessibilityIdentifier("desktop.detail.copy")
            .uiSmokeControl(id: "desktop.detail.copy", action: copy)
            .disabled(!canMutate)
        let export = { store.saveEventPDF(item.id, from: .desktop) }
        AuroraSymbolAction(symbolName: EventPDF.symbol, surface: .desktopDetail, tone: .ink,
            accessibilityLabel: AppText.string("event.pdf.save"), action: export)
            .fixedSize()
            .help(AppText.string("event.pdf.save"))
            .accessibilityIdentifier("desktop.detail.exportPDF")
            .uiSmokeControl(id: "desktop.detail.exportPDF", action: export)
            .disabled(!canMutate || confirmingDeletion || store.hasPendingPersistence || store.isExportingEventPDF)
        AuroraSymbolAction(symbolName: "trash", surface: .desktopDetail, tone: .ink, role: .destructive,
            accessibilityLabel: AppText.string("desktop.detail.deleteNamed", item.displayTitle), action: requestDeletion)
            .fixedSize()
            .help(AppText.string("event.delete"))
            .accessibilityIdentifier("desktop.detail.delete")
            .uiSmokeControl(id: "desktop.detail.delete", action: requestDeletion)
            .deletionConfirmationFocus(focus, equals: .desktopTrigger, showsEffect: showsFocusEffect, activate: requestDeletion)
            .disabled(!canMutate || confirmingDeletion)
    }

    private var eventIdentity: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Text(desktopSearchAttributedText(item.displayTitle, search: search, color: searchColor))
                    .font(.custom("Georgia", size: 27)).tracking(-0.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DesktopCalendarLeaf(item: item, featured: false, role: "detail")
                    .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                DesktopEventDateLabel(item: item, dateLabel: presentation.dateLabel, role: "detail")
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .layoutPriority(1)
                if item.showsWeather, let forecast = weather.forecast(for: item.date) {
                    DesktopForecastLabel(forecast: forecast)
                        .fixedSize()
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .uiSmokeControl(id: "desktop.weather.detail.\(item.id)", value: { "available" })
                }
            }
            .frame(height: 18, alignment: .leading)
            .uiSmokeControl(id: "desktop.detail.metadata.\(item.id)")
            Text(presentation.remainingLabel)
                .font(.custom("Georgia", size: 23))
                .foregroundStyle(presentation.isToday
                    ? palette.todayColor(for: colorScheme,
                                                  highContrast: accessibilitySettings.prefersHighContrast)
                    : presentation.isPast ? palette.secondaryInk(for: colorScheme)
                    : palette.accent(for: colorScheme,
                                              highContrast: accessibilitySettings.prefersHighContrast))
        }
        .uiSmokeControl(id: "desktop.detail.identity")
    }

    private var checklist: some View {
        DesktopSavedChecklist(ownerID: .event(item.id), subtasks: item.subtasks, search: search,
                             canMutate: canMutate, canReorder: canBeginTransfer(),
                             toggleSubtask: toggleSubtask, saveSubtaskOrder: saveSubtaskOrder) { subtask in
            SubtaskTransferButton(store: store, editorSession: editorSession,
                                  eventID: item.id, subtask: subtask, surface: .desktop,
                                  canBegin: canBeginTransfer)
        } inline: { subtask in
            SubtaskTransferForm(store: store, editorSession: editorSession, eventID: item.id,
                                subtaskID: subtask.id, surface: .desktop)
        }
    }

    private func saveSubtaskOrder(_ move: SubtaskReorder, _ index: Int) async -> Bool {
        guard canBeginTransfer(), !editorSession.hasActiveEditor else { return false }
        return await store.reorderSubtask(owner: .event(item.id), move: move, to: index)
    }
}

struct DesktopRecordDetail: View {
    @Environment(\.countdownPalette) private var palette
    let record: UndatedRecord
    let search: DesktopEventSearch
    let canMutate: Bool
    let canReorder: Bool
    let editorPresented: Bool
    let edit: () -> Void
    let delete: () -> Void
    let toggleSubtask: (UUID) -> Void
    let saveSubtaskOrder: (SubtaskReorder, Int) async -> Bool
    let openLink: (EventLink) -> Void
    let openAttachment: (EventAttachment) -> Void
    let attachmentThumbnailURL: @MainActor (EventAttachment) async -> URL?
    let showAttachments: () -> Void
    let attachmentEntryFocus: FocusState<DesktopAttachmentEntry?>.Binding
    @ObservedObject var onboarding: OnboardingSession = .inactive
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DesktopSavedDetail(
            owner: SavedMaterialOwner(record), note: record.note, search: search, heading: AppText.string("record.title"),
            canMutate: canMutate, editorPresented: editorPresented, delete: delete, openLink: openLink,
            openAttachment: openAttachment, attachmentThumbnailURL: attachmentThumbnailURL,
            showAttachments: showAttachments, attachmentEntryFocus: attachmentEntryFocus,
            actions: recordActions, identity: { recordIdentity }
        ) {
            if !record.subtasks.isEmpty {
                DesktopSavedChecklist(ownerID: .record(record.id), subtasks: record.subtasks, search: search,
                                     canMutate: canMutate, canReorder: canReorder,
                                     toggleSubtask: toggleSubtask, saveSubtaskOrder: saveSubtaskOrder,
                                     onboarding: onboarding) { _ in
                    EmptyView()
                } inline: { _ in
                    EmptyView()
                }
            }
        }
    }

    @ViewBuilder
    private func recordActions(
        confirmingDeletion: Bool, focus: FocusState<DeletionConfirmationFocus?>.Binding,
        showsFocusEffect: Binding<Bool>,
        requestDeletion: @escaping () -> Void
    ) -> some View {
        let editLabel = AppText.string("desktop.record.edit")
        AuroraSymbolAction(symbolName: "pencil", surface: .desktopDetail, tone: .ink,
                           accessibilityLabel: editLabel, action: edit)
            .fixedSize()
            .help(editLabel)
            .accessibilityIdentifier("desktop.record.detail.edit")
            .uiSmokeControl(id: "desktop.record.detail.edit", action: edit)
            .disabled(!canMutate)
        AuroraSymbolAction(symbolName: "trash", surface: .desktopDetail, tone: .ink, role: .destructive,
                           accessibilityLabel: AppText.string("desktop.record.deleteNamed", record.title),
                           action: requestDeletion)
            .fixedSize()
            .help(AppText.string("record.delete"))
            .accessibilityIdentifier("desktop.record.detail.delete")
            .uiSmokeControl(id: "desktop.record.detail.delete", action: requestDeletion)
            .deletionConfirmationFocus(focus, equals: .desktopTrigger, showsEffect: showsFocusEffect, activate: requestDeletion)
            .disabled(!canMutate || confirmingDeletion)
    }

    private var recordIdentity: some View {
        let color = palette.accent(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
        return Text(desktopSearchAttributedText(record.title, search: search, color: color))
            .font(.custom("Georgia", size: 27)).tracking(-0.5)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct DesktopSavedDetail<Actions: View, Identity: View, Checklist: View>: View {
    @Environment(\.countdownPalette) private var palette
    let owner: SavedMaterialOwner
    let note: String?
    let search: DesktopEventSearch
    let heading: String
    let canMutate: Bool
    let editorPresented: Bool
    let delete: () -> Void
    let openLink: (EventLink) -> Void
    let openAttachment: (EventAttachment) -> Void
    let attachmentThumbnailURL: @MainActor (EventAttachment) async -> URL?
    let showAttachments: () -> Void
    let attachmentEntryFocus: FocusState<DesktopAttachmentEntry?>.Binding
    var favoriteTipDismiss: (() -> Void)?
    @ViewBuilder let actions: (Bool, FocusState<DeletionConfirmationFocus?>.Binding, Binding<Bool>, @escaping () -> Void) -> Actions
    @ViewBuilder let identity: () -> Identity
    @ViewBuilder let checklist: () -> Checklist
    @State private var deletionPhase: DeletionConfirmationPhase = .closed
    @State private var showsDeletionFocusEffect = true
    @FocusState private var deletionFocus: DeletionConfirmationFocus?
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    private var isEvent: Bool { owner.collection == .events }
    private var confirmingDeletion: Bool { deletionPhase != .closed }

    var body: some View {
        let detailID = isEvent ? "desktop.detail.\(owner.id)" : "desktop.record.detail.\(owner.id)"
        VStack(spacing: 0) {
            header
            Divider()
            if !confirmingDeletion, let favoriteTipDismiss {
                OnboardingHintView(kind: .favorite, controlPrefix: "desktop.onboarding.tip.favorite",
                                   alignment: .trailing, pointerInset: 109, dismiss: favoriteTipDismiss)
                    .padding(.horizontal, 24)
            }
            DeletionConfirmationDisclosure(phase: deletionPhase, onRevealed: finishDeletionReveal) {
                deletionConfirmation
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    identity()
                    description
                    checklist()
                    SavedAttachmentSection(owner: owner, compact: false,
                                           open: openAttachment, thumbnailURL: attachmentThumbnailURL,
                                           showAll: showAttachments, desktopEntryFocus: attachmentEntryFocus)
                        .id(owner.id)
                    SavedLinkSection(owner: owner, surface: "desktop", open: openLink)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surface(for: colorScheme, elevated: false,
                                            highContrast: accessibilitySettings.prefersHighContrast))
        .background {
            if let requestID = deletionPhase.requestID, isEnabled && canMutate {
                // Escape is available from the window's search field while the card is still opening.
                Button(AppText.string("deletion.cancel")) { cancelDeletion(requestID) }
                    .keyboardShortcut(.cancelAction)
                    .focusable(false)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(detailID)
        .uiSmokeControl(id: detailID)
        .onDisappear { deletionPhase = .closed }
        .uiSmokeControl(id: "desktop.inspector", value: { owner.id.uuidString })
    }

    private var header: some View {
        HStack(spacing: isEvent ? 3 : 8) {
            Text(heading)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            actions(confirmingDeletion, $deletionFocus, $showsDeletionFocusEffect, requestDeletion)
        }
        .font(.system(size: 16, weight: .regular))
        .padding(.leading, 24)
        .padding(.trailing, isEvent ? 12 : 24)
        .frame(height: 54)
        .uiSmokeControl(id: isEvent ? "desktop.detail.header" : "desktop.record.detail.header")
    }

    @ViewBuilder private var description: some View {
        if let note, !note.isEmpty {
            let color = palette.accent(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
            VStack(alignment: .leading, spacing: 8) {
                Text(isEvent ? AppText.string("event.note") : AppText.string("record.note"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.ink(for: colorScheme))
                Text(desktopSearchAttributedText(note, search: search, color: color))
                    .font(.system(size: 13)).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    // Discard the native selection across the editor sheet's focus handoff.
                    .id(editorPresented)
            }
            .uiSmokeControl(id: isEvent ? "desktop.detail.note" : "desktop.record.detail.note")
        }
    }

    private var deletionConfirmation: some View {
        let controlPrefix = isEvent ? "desktop.delete" : "desktop.record.delete"
        return DeletionConfirmation(
            kind: isEvent ? .event : .record,
            name: owner.displayTitle,
            controlPrefix: controlPrefix,
            requestID: deletionPhase.requestID,
            focus: $deletionFocus,
            showsFocusEffect: $showsDeletionFocusEffect,
            confirmDisabled: !deletionPhase.isReady || !canMutate,
            cancel: cancelDeletion,
            confirm: confirmDeletion
        )
        .accessibilityIdentifier("\(controlPrefix).confirmation")
        .uiSmokeControl(id: "\(controlPrefix).confirmation", value: { owner.displayTitle })
    }

    private func requestDeletion() {
        guard canMutate, !confirmingDeletion else { return }
        showsDeletionFocusEffect = DeletionConfirmationFocus.keyboardEventIsCurrent
        deletionPhase = .revealing(UUID())
    }

    private func finishDeletionReveal(_ requestID: UUID) {
        guard deletionPhase == .revealing(requestID) else { return }
        deletionPhase = .ready(requestID)
    }

    private func cancelDeletion(_ requestID: UUID) {
        guard deletionPhase.requestID == requestID else { return }
        showsDeletionFocusEffect = DeletionConfirmationFocus.keyboardEventIsCurrent
        deletionPhase = .closed
        Task { @MainActor in
            await Task.yield()
            guard deletionPhase == .closed, isEnabled, canMutate else { return }
            if NSApp.isFullKeyboardAccessEnabled { deletionFocus = .desktopTrigger }
        }
    }

    private func confirmDeletion(_ requestID: UUID) {
        guard deletionPhase == .ready(requestID), isEnabled, canMutate else { return }
        deletionPhase = .closed
        deletionFocus = nil
        delete()
    }
}

private struct DesktopSavedChecklist<Trailing: View, Inline: View>: View {
    @Environment(\.countdownPalette) private var palette
    let ownerID: SavedMaterialOwnerID
    let subtasks: [Subtask]
    let search: DesktopEventSearch
    let canMutate: Bool
    let canReorder: Bool
    let toggleSubtask: (UUID) -> Void
    let saveSubtaskOrder: (SubtaskReorder, Int) async -> Bool
    @ObservedObject var onboarding: OnboardingSession = .inactive
    @ViewBuilder let trailing: (Subtask) -> Trailing
    @ViewBuilder let inline: (Subtask) -> Inline
    @FocusState private var onboardingCheckboxFocus: UUID?
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @Environment(\.colorScheme) private var colorScheme

    private var controlPrefix: String { ownerID.collection == .events ? "desktop" : "desktop.record" }
    private var searchColor: Color {
        palette.accent(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
    }

    var body: some View {
        let completed = subtasks.filter(\.isCompleted).count
        let progress = subtasks.isEmpty ? "empty" : "\(completed)/\(subtasks.count)"
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(AppText.string("subtask.heading"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.ink(for: colorScheme))
                    .uiSmokeControl(id: "\(controlPrefix).subtasks.heading.\(ownerID.id)")
                Spacer()
                DesktopCompletionLabel(tasks: subtasks)
                    .labelStyle(DesktopSummaryLabelStyle(controlID: "\(controlPrefix).summary.details.tasks.\(ownerID.id)"))
                    .uiSmokeControl(id: "\(controlPrefix).checklist.progress", value: { progress })
            }
            if subtasks.isEmpty {
                Text(AppText.string("desktop.detail.noSubtasks"))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
            } else {
                SubtaskReorderRows(subtasks: subtasks, spacing: 13, isEnabled: canReorder,
                                   save: saveSubtaskOrder, row: subtaskRow)
                    .animation(accessibilitySettings.prefersReducedMotion ? nil : .easeInOut(duration: 0.15),
                               value: subtasks.map(\.isCompleted))
                    .transaction { transaction in
                        if accessibilitySettings.prefersReducedMotion {
                            transaction.animation = nil
                            transaction.disablesAnimations = true
                        }
                    }
            }
            if completed > 0 && completed == subtasks.count {
                Label(AppText.string("subtask.finished"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.todayColor(for: colorScheme,
                                                                highContrast: accessibilitySettings.prefersHighContrast))
                    .accessibilityIdentifier("\(controlPrefix).checklist.complete")
                    .uiSmokeControl(id: "\(controlPrefix).checklist.complete")
            }
        }
        .uiSmokeControl(id: "\(controlPrefix).detail.checklist")
        .onAppear(perform: focusOnboardingCheckbox)
        .onChange(of: visibleLessonCheckbox) { _ in focusOnboardingCheckbox() }
    }

    private var visibleLessonCheckbox: UUID? {
        guard ownerID.collection == .records, canMutate,
              case let .checklist(recordID, taskID)? = onboarding.tip(on: .desktop), recordID == ownerID.id,
              subtasks.contains(where: { $0.id == taskID && !$0.isCompleted }) else { return nil }
        return taskID
    }

    private func focusOnboardingCheckbox() {
        onboardingCheckboxFocus = visibleLessonCheckbox
    }

    private func subtaskRow(_ subtask: Subtask, _ interaction: SubtaskReorderInteraction?) -> some View {
        let control = "\(controlPrefix).subtask.toggle.\(subtask.id)"
        let fontSize: CGFloat = 13
        let rowFont = NSFont.systemFont(ofSize: fontSize)
        let firstLineCenter = ceil(rowFont.ascender - rowFont.descender + rowFont.leading) / 2
        let tip = OnboardingTip.checklist(recordID: ownerID.id, subtaskID: subtask.id)
        let showsTip = visibleLessonCheckbox == subtask.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .checklistFirstLineCenter, spacing: 0) {
                Toggle(isOn: Binding(get: { subtask.isCompleted }, set: { _ in toggleSubtask(subtask.id) })) {
                    Text(desktopSearchAttributedText(subtask.text, search: search, color: searchColor))
                        .font(.system(size: fontSize))
                        .strikethrough(subtask.isCompleted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .uiSmokeControl(id: "\(controlPrefix).subtask.text.\(subtask.id)")
                }
                .toggleStyle(.checkbox)
                .alignmentGuide(.checklistFirstLineCenter) { _ in firstLineCenter }
                .modifier(interaction ?? .disabled)
                .accessibilityIdentifier(control)
                .accessibilityHint(showsTip ? OnboardingHintKind.checklist.message : "")
                .onboardingLessonFocus(when: showsTip, selection: $onboardingCheckboxFocus, equals: subtask.id) {
                    toggleSubtask(subtask.id)
                }
                .uiSmokeControl(id: control, action: { toggleSubtask(subtask.id) },
                                value: { subtask.isCompleted ? "on" : "off" })
                .disabled(!canMutate)
                trailing(subtask)
            }
            if showsTip {
                OnboardingHintView(kind: .checklist, controlPrefix: "desktop.onboarding.tip.checklist") {
                    onboarding.dismissTip(tip)
                }
            }
            inline(subtask)
        }
    }
}
