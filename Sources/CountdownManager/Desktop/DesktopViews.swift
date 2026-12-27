import AppKit
import Combine
import CountdownCore
import SwiftUI

enum DesktopPanelDestination {
    case panel, money
    case timerLesson(onPresented: () -> Void)
}

struct DesktopRootView: View {
    private var palette: WindowPalette {
        accessibilitySettings.palette.desktop.withContrast(accessibilitySettings.prefersHighContrast)
    }

    private enum DesktopSheet: Equatable {
        case editor
        case recordEditor
        case moneyEditor
        case moneyBalance
        case moneyReport
        case week
        case textAttachment
        case settings
    }

    private enum PendingAction {
        case toggleSubtask(ownerID: SavedMaterialOwnerID, subtaskID: UUID)
        case toggleFavorite(eventID: UUID)
        case delete(eventID: UUID)
        case deleteRecord(recordID: UUID)
        case editRecord(recordID: UUID?)
        case edit(itemID: UUID?, preset: DayCreationPreset?, selectDate: Bool)
        case copy(sourceID: UUID)
        case week(DayCreationWeek)

        var section: PlannerSection {
            switch self {
            case let .toggleSubtask(ownerID, _): ownerID.plannerSection
            case .deleteRecord, .editRecord: .records
            default: .events
            }
        }
    }

    @ObservedObject var store: Store
    @ObservedObject var updates: ApplicationUpdates
    @ObservedObject var editorSession: EventEditorSession
    @ObservedObject var keepAwake: KeepAwakeController
    @ObservedObject var weather: WeatherController
    @ObservedObject var accessibilitySettings: AuroraAccessibilitySettings
    @ObservedObject var visualEnvironment: UISmokeVisualEnvironment
    @ObservedObject var appPreferences: ApplicationPreferences
    @ObservedObject var onboarding: OnboardingSession = .inactive
    var moneyHandoff: MoneyHandoff?
    let showPanel: () -> Void
    let switchToPanel: (DesktopPanelDestination) -> Void
    let diagnosticsContext: () -> DiagnosticExportContext
    var showWhatsNew: () -> Void = {}
    var smokeControlScope = ""
    var registerPasteAction: (((() -> Void)?) -> Void)?
    @State private var mode = DesktopEventViewMode.collection
    @State private var section = PlannerSection.events
    @State private var browsingMoney = false
    @State private var moneyDay: Day?
    @State private var moneyDayRevealID: UUID?
    @State private var editingMoney: MoneyOperation?
    @State private var moneyEditorDay: Day?
    @State private var lastMoneyHandoffID: UUID?
    @State private var eventQuery = ""
    @State private var recordQuery = ""
    @State private var moneyQuery = ""
    @State private var moneySearchScope = MoneySearchScope.all
    @State private var selectedEventID: UUID?
    @State private var selectedRecordID: UUID?
    @StateObject private var attachmentPreview = AttachmentPreviewSession()
    @State private var attachmentEntry: DesktopAttachmentEntry?
    // Retain ownership through native dismissal so background actions cannot enter while the sheet is closing.
    @State private var presentedSheet: DesktopSheet?
    @State private var sheetIsClosing = false
    @State private var showWhatsNewAfterSettings = false
    @State private var showingOnboardingHelp = false
    @State private var onboardingHelpState = OnboardingHelpState()
    @State private var onboardingEditorReturn: OnboardingEditorReturn?
    @State private var onboardingFirstStepFocus: OnboardingFirstStepFocusRequest?
    @State private var textAttachmentRequest: TextAttachmentRequest?
    @State private var editing: Countdown?
    @State private var editingRecord: UndatedRecord?
    @State private var copying: Countdown?
    @State private var dayPreset: DayCreationPreset?
    @State private var weekCreation: DayCreationWeek?
    @State private var selectDayDate = false
    @State private var pendingActions: [PendingAction] = []
    @State private var isProcessingActions = false
    @State private var deletingItem: (section: PlannerSection, id: UUID)?
    @FocusState private var searchFocused: Bool
    @FocusState private var onboardingHelpFocused: Bool
    @FocusState private var attachmentEntryFocused: DesktopAttachmentEntry?
    @Environment(\.colorScheme) private var systemColorScheme

    private var colorScheme: ColorScheme {
        appPreferences.colorScheme(overriding: visualEnvironment.colorSchemeOverride) ?? systemColorScheme
    }
    private var collection: DesktopEventCollection {
        DesktopEventCollection(orderedEvents: store.active, today: store.today, primaryID: store.data.primaryID,
                               query: eventQuery)
    }
    private var recordCollection: [UndatedRecord] {
        DesktopEventSearch(recordQuery).matchingRecords(in: store.records)
    }
    private var query: Binding<String> { section == .events ? $eventQuery : $recordQuery }
    private var search: DesktopEventSearch { DesktopEventSearch(query.wrappedValue) }
    private var selectedID: UUID? {
        get { section == .events ? selectedEventID : selectedRecordID }
        nonmutating set {
            if section == .events { selectedEventID = newValue }
            else { selectedRecordID = newValue }
        }
    }
    private func creationIsAvailable(in scope: PlannerSection) -> Bool {
        scope == .events ? store.eventCreationIsAvailable : store.recordCreationIsAvailable
    }
    private var canMutate: Bool {
        creationIsAvailable(in: section) && (!store.hasPendingPersistence || isProcessingActions)
            && !editorSession.hasActiveEditor && !showingSettings && !showingEditor && !showingAttachmentReader
            && !hasQueuedEditor
    }
    private var hasQueuedEditor: Bool {
        pendingActions.contains {
            switch $0 {
            case .edit, .copy, .week, .editRecord: return true
            default: return false
            }
        }
    }
    private var canDrainActions: Bool {
        !showingAttachmentReader
            && (!editorSession.hasActiveEditor || (editorSession.desktopIsPresented && hasQueuedEditor))
    }
    private var canPresentSettings: Bool {
        !showingEditor && !showingSettings && !editorSession.hasActiveEditor && !showingAttachmentReader
            && !store.hasPendingPersistence
    }
    private var canSwitchToPanel: Bool {
        !showingEditor && !showingSettings && !editorSession.desktopIsPresented && !showingAttachmentReader
    }
    private var canBrowseSelection: Bool {
        !editorSession.subtaskTransferIsSaving && !store.isResolvingMaterials && !hasQueuedEditor
            && presentedSheet == nil && !showingAttachmentReader
    }
    private var attachmentOwnerID: SavedMaterialOwnerID? {
        guard let selection = attachmentPreview.selection else { return nil }
        return selection.collection == .events ? .event(selection.eventID) : .record(selection.eventID)
    }
    private var attachmentOwner: SavedMaterialOwner? { attachmentOwnerID.flatMap(store.savedMaterialOwner) }
    private var showingAttachmentReader: Bool { attachmentPreview.selection != nil }
    private var showingEditor: Bool {
        presentedSheet == .editor || presentedSheet == .recordEditor || presentedSheet == .textAttachment
            || presentedSheet == .week || presentedSheet == .moneyEditor || presentedSheet == .moneyBalance
            || presentedSheet == .moneyReport
    }
    private var showingSettings: Bool { presentedSheet == .settings }
    private var showsFirstSteps: Bool {
        !editorSession.hasActiveEditor && !store.hasPendingPersistence
            && (browsingMoney || store.eventCreationIsAvailable || store.recordCreationIsAvailable)
            && onboarding.showsFirstSteps(on: .desktop)
    }
    private var coversInspector: Bool { showingOnboardingHelp || showsFirstSteps }

    private var onboardingActions: Set<OnboardingAction> {
        var actions = Set<OnboardingAction>()
        if canSwitchToPanel { actions.insert(.timer) }
        guard !hasQueuedEditor, !editorSession.hasActiveEditor, !store.hasPendingPersistence,
              presentedSheet == nil, !showingAttachmentReader else { return actions }
        if store.eventCreationIsAvailable { actions.insert(.countdown) }
        if store.recordCreationIsAvailable { actions.insert(.record) }
        if canBeginMoneyTask { actions.insert(.money) }
        return actions
    }
    private var sheetPresentation: Binding<Bool> {
        Binding(get: { presentedSheet != nil && !sheetIsClosing }, set: { requested in
            if !requested { dismissSheet() }
        })
    }

    var body: some View {
        let collection = collection
        let records = recordCollection
        let visibleIDs = section == .events ? collection.events.map(\.id) : records.map(\.id)
        VStack(spacing: 0) {
            desktopCommandBar
            Divider()
            if let error = store.error, !showingEditor, !showingAttachmentReader { errorBanner(error) }
            if editorSession.isPresented || editorSession.subtaskTransfer?.surface == .panel { panelEditorBanner }
            ZStack {
                splitContent(collection, records: records)
                    .opacity(browsingMoney ? 0 : 1)
                    .disabled(browsingMoney)
                    .allowsHitTesting(!browsingMoney)
                    .accessibilityHidden(browsingMoney)
                moneyContent
                    .opacity(browsingMoney ? 1 : 0)
                    .disabled(!browsingMoney)
                    .allowsHitTesting(browsingMoney)
                    .accessibilityHidden(!browsingMoney)
            }
            Divider()
            footer
        }
        .frame(minWidth: DesktopWindowController.minimumContentSize.width,
               minHeight: DesktopWindowController.minimumContentSize.height)
        .background(palette.canvas(for: colorScheme))
        .foregroundStyle(palette.ink(for: colorScheme))
        .tint(palette.accent(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast))
        // Leave the split mounted at its original size to preserve both browsing positions.
        .opacity(showingAttachmentReader ? 0 : 1)
        .disabled(presentedSheet != nil || showingAttachmentReader || store.isArchiving)
        .allowsHitTesting(presentedSheet == nil && !showingAttachmentReader)
        .accessibilityHidden(presentedSheet != nil || showingAttachmentReader)
        .overlay {
            if let ownerID = attachmentOwnerID, let owner = attachmentOwner {
                DesktopAttachmentReader(owner: owner, session: attachmentPreview, back: closeAttachmentReader,
                    resolveURL: { [store] attachment, _ in await store.attachmentThumbnailURL(attachment, owner: ownerID) },
                    openExternally: { [store] attachment, _ in await store.openAttachmentExternally(attachment, owner: ownerID) },
                    errorBanner: {
                        if let error = attachmentPreview.externalOpenError {
                            errorBanner(error, dismiss: attachmentPreview.dismissExternalOpenError)
                        } else if let error = store.error {
                            errorBanner(error)
                        }
                    }
                )
            }
        }
        .sheet(isPresented: sheetPresentation, onDismiss: finishSheetDismissal) {
            sheetContent
                .foregroundStyle(palette.ink(for: colorScheme))
                .tint(palette.accent(for: colorScheme,
                                             highContrast: accessibilitySettings.prefersHighContrast))
                .background(AuroraPanelCanvas())
                .background(DesktopSheetTerminationPolicy(preventsTermination: showingEditor))
                .interactiveDismissDisabled()
                .disabled(sheetIsClosing)
                .allowsHitTesting(!sheetIsClosing)
                .accessibilityHidden(sheetIsClosing)
        }
        .environmentObject(accessibilitySettings)
        .environment(\.countdownPalette, palette)
        .environmentObject(appPreferences)
        .environment(\.locale, appPreferences.language.locale)
        .environment(\.colorScheme, colorScheme)
        .onAppear {
            reconcileSelection(visibleIDs)
            registerPasteAction?(pasteTextAttachment)
        }
        .onDisappear { registerPasteAction?(nil) }
        .onChange(of: visibleIDs) { reconcileSelection($0) }
        .onReceive(moneyHandoff?.desktop.eraseToAnyPublisher()
            ?? Empty<MoneyHandoff.DesktopRequest?, Never>().eraseToAnyPublisher()) { request in
            applyMoneyHandoff(request)
        }
        .onChange(of: canBrowseSelection) { allowed in
            if allowed { applyMoneyHandoff(moneyHandoff?.desktop.value) }
        }
        .onChange(of: search.query) { _ in
            if onboarding.tip(on: .desktop)?.targetID != selectedID { onboarding.abandonTip(on: .desktop) }
        }
        .onChange(of: moneySearch.isActive) { active in
            if !active { moneySearchScope = .all }
        }
        .onChange(of: section) { value in
            if value == .records, editorSession.subtaskTransfer?.surface == .desktop {
                editorSession.endSubtaskTransfer()
            }
        }
        .onChange(of: editorSession.hasActiveEditor) { active in
            if active { onboarding.abandonTip(on: .desktop) }
            processPendingActions()
        }
        .onChange(of: store.hasPendingPersistence) { _ in processPendingActions() }
        .onChange(of: onboarding.isOpen(on: .desktop)) { isOpen in
            if !isOpen { onboardingFirstStepFocus = nil }
        }
        .onChange(of: store.eventCreationIsAvailable) { _ in processPendingActions() }
        .onChange(of: store.recordCreationIsAvailable) { _ in processPendingActions() }
        .onChange(of: showingSettings) { _ in processPendingActions() }
        .onChange(of: showingAttachmentReader) { showing in
            if !showing {
                attachmentEntryFocused = attachmentEntry
                attachmentEntry = nil
                processPendingActions()
            }
        }
        .onChange(of: attachmentOwner) { owner in
            guard showingAttachmentReader else { return }
            attachmentPreview.reconcile(owner: owner)
            if !showingAttachmentReader { attachmentEntry = nil }
        }
        .onChange(of: selectedID) { selectedID in
            if let targetID = onboarding.tip(on: .desktop)?.targetID, targetID != selectedID {
                onboarding.abandonTip(on: .desktop)
            }
            if let transfer = editorSession.subtaskTransfer, transfer.surface == .desktop,
               transfer.eventID != selectedID {
                editorSession.endSubtaskTransfer()
            }
            if let ownerID = attachmentOwnerID, ownerID.id != selectedID {
                attachmentEntry = nil
                attachmentPreview.close()
            }
        }
        .onChange(of: isProcessingActions) { _ in processPendingActions() }
        .onReceive(store.$data) { _ in
            DispatchQueue.main.async {
                if !store.hasPendingPersistence {
                    editorSession.reconcileSubtaskTransfer(items: store.data.items, today: store.today)
                }
                processPendingActions()
            }
        }
        .onChange(of: store.today) { _ in
            editorSession.reconcileSubtaskTransfer(items: store.data.items, today: store.today)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.root")
        .uiSmokeControl(id: "desktop.root")
        .uiSmokeControl(id: "desktop.onboarding.firstSteps.focusRequest",
                        value: { onboardingFirstStepFocus?.action.rawValue ?? "none" })
        .uiSmokeControlScope(smokeControlScope)
    }

    @ViewBuilder private var sheetContent: some View {
        switch presentedSheet {
        case .editor:
            VStack(spacing: 0) {
                if let error = store.error { errorBanner(error) }
                EditorView(store: store, item: editing, copying: copying, dayPreset: dayPreset, selectDayDate: selectDayDate,
                           didSave: eventSaved, done: dismissSheet)
            }
            .frame(width: 430, height: 600)
        case .recordEditor:
            VStack(spacing: 0) {
                if let error = store.error { errorBanner(error) }
                EditorView(store: store, record: editingRecord, didSave: recordSaved, done: dismissSheet)
            }
            .frame(width: 430, height: 600)
        case .moneyEditor:
            MoneyEditorView(store: store.money, operation: editingMoney, defaultDay: moneyEditorDay ?? store.today,
                today: store.today, saved: moneySaved, close: dismissSheet)
                .frame(width: 430, height: 560)
        case .moneyBalance:
            MoneyBalanceEditorView(store: store.money, close: dismissSheet)
                .frame(width: 400, height: 240)
        case .moneyReport:
            MoneyReportView(store: store.money, selectedDay: moneyDay ?? store.today, today: store.today, close: dismissSheet)
        case .week:
            if let weekCreation {
                VStack(spacing: 0) {
                    if let error = store.error { errorBanner(error) }
                    WeekDayCreationView(store: store, week: weekCreation,
                                        didCreate: weekCreated, cancel: dismissSheet)
                }
                .frame(width: 430, height: 560)
            }
        case .textAttachment:
            if let request = textAttachmentRequest {
                VStack(spacing: 0) {
                    if let error = store.error { errorBanner(error) }
                    TextAttachmentComposer(text: request.text,
                        eventTitle: store.savedMaterialOwner(request.ownerID)?.displayTitle ?? request.ownerID.unavailableTitle,
                        submit: { text in
                            let saved = await store.appendMaterials(EventMaterials(textFile: text), to: request.ownerID)
                            if saved { dismissSheet() }
                            return saved
                        }, cancel: dismissSheet)
                }
                .frame(width: 430, height: 600)
            }
        case .settings:
            SettingsView(store: store, updates: updates, keepAwake: keepAwake, weather: weather,
                         diagnosticsContext: diagnosticsContext, showWhatsNew: presentWhatsNewFromSettings,
                         back: dismissSettings,
                         backShortcut: .cancelAction, showsCloseButton: true)
                .frame(width: 430, height: 560)
                .background {
                    DesktopSheetBackdropDismissal(isEnabled: !sheetIsClosing && !store.isExportingDiagnostics && !store.isArchiving,
                                                  dismiss: dismissSettings)
                }
                .accessibilityIdentifier("desktop.settings.pane")
                .uiSmokeControl(id: "desktop.settings.pane")
        case nil:
            EmptyView()
        }
    }

    private func splitContent(_ collection: DesktopEventCollection, records: [UndatedRecord]) -> some View {
        GeometryReader { geometry in
            let available = max(0, geometry.size.width - 1)
            let minimum = min(desktopMinimumPaneWidth(contentWidth: geometry.size.width), available / 2)
            let maximum = available - minimum
            HSplitView {
                // Each scroll view owns its viewport even while the other section is visible.
                ZStack {
                    plannerBrowser(.events, collection: collection, records: [])
                    plannerBrowser(.records, collection: collection, records: records)
                }
                .frame(minWidth: minimum, maxWidth: maximum)
                .layoutPriority(1)
                .background { DesktopDividerAnchor(target: .planner) }
                .uiSmokeControl(id: "desktop.overview")
                ZStack {
                    savedInspector(collection, records: records)
                        .opacity(coversInspector ? 0 : 1)
                        .disabled(coversInspector)
                        .allowsHitTesting(!coversInspector)
                        .accessibilityHidden(coversInspector)
                    if !browsingMoney { inspectorGuidance(in: section) }
                }
                .frame(minWidth: minimum, maxWidth: maximum)
            }
            .overlay { DesktopDividerGrip(target: .planner, isEnabled: !browsingMoney && canResizeDesktopSplit) }
            .uiSmokeControl(id: "desktop.split")
        }
    }

    private func plannerBrowser(
        _ browserSection: PlannerSection, collection: DesktopEventCollection, records: [UndatedRecord]
    ) -> some View {
        let isEvents = browserSection == .events
        let isActive = section == browserSection && !browsingMoney
        let browserSearch = DesktopEventSearch(isEvents ? eventQuery : recordQuery)
        let canCreate = isActive && canMutate
        return DesktopEventBrowser(
            store: store, weather: weather, section: browserSection, collection: collection, records: records, mode: mode,
            selectedID: isEvents ? selectedEventID : selectedRecordID, search: browserSearch,
            select: { id in
                guard canBrowseSelection, section == browserSection, !browsingMoney else { return }
                selectedID = id
            }, resetFilters: {
                guard canBrowseSelection, section == browserSection, !browsingMoney else { return }
                resetFilters()
            }, create: {
                guard section == browserSection, !browsingMoney else { return }
                if isEvents { beginEditor(preset: .today(store.today)) }
                else { beginRecordEditor() }
            }, canCreate: canCreate,
            canReorderRecords: !isEvents && canCreate && !store.hasPendingPersistence && !isProcessingActions
                && pendingActions.isEmpty && browserSearch.query.isEmpty && records.count > 1,
            editorSession: editorSession, showTextAttachment: presentTextAttachment
        )
        .opacity(isActive ? 1 : 0)
        .disabled(!isActive)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
    }

    private var canResizeDesktopSplit: Bool {
        presentedSheet == nil && !showingAttachmentReader
    }

    @ViewBuilder private func inspectorGuidance(in activeSection: PlannerSection) -> some View {
        if showingOnboardingHelp {
            OnboardingHelpView(onDesktop: true, money: store.money, state: $onboardingHelpState,
                isActive: presentedSheet == nil, enabledActions: onboardingActions,
                choose: chooseOnboardingAction, showFirstSteps: replayOnboarding, dismiss: dismissOnboardingHelp,
                activeSection: activeSection)
        } else if showsFirstSteps {
            OnboardingFirstStepsView(onDesktop: true, money: store.money,
                isActive: presentedSheet == nil && !sheetIsClosing,
                isReplay: onboarding.isReplaying(on: .desktop), enabledActions: onboardingActions,
                focusRequest: $onboardingFirstStepFocus, choose: chooseOnboardingAction) {
                onboardingFirstStepFocus = nil
                onboarding.skipFirstSteps()
            }
        }
    }

    private var moneyContent: some View {
        MoneyDesktopView(store: store.money, today: store.today, canMutate: canUseMoneyActions,
            selectedDay: $moneyDay, dayRevealID: moneyDayRevealID, edit: { beginMoneyEditor($0) },
            editBalance: presentMoneyBalance, editingBalance: presentedSheet == .moneyBalance,
            dismissals: moneyHandoff?.leavingDesktop.eraseToAnyPublisher(),
            search: moneySearch, searchScope: $moneySearchScope,
            showsGuidance: browsingMoney && coversInspector, canResize: browsingMoney && canResizeDesktopSplit) {
            AnyView(inspectorGuidance(in: .money))
        }
    }

    @ViewBuilder private func savedInspector(_ collection: DesktopEventCollection, records: [UndatedRecord]) -> some View {
        if section == .records, let selection = records.first(where: { $0.id == selectedID }) {
            recordDetail(selection)
                .id(selection.id)
                .modifier(detailMaterialTarget(.record(selection.id)))
        } else if section == .events, let selection = collection.events.first(where: { $0.id == selectedID }) {
            DesktopEventDetail(
                store: store, editorSession: editorSession, item: selection, today: store.today, primaryID: store.data.primaryID,
                weather: weather, search: search,
                canMutate: canMutate && !deletionIsPending(selection.id, in: .events),
                canBeginTransfer: { canMutate && !isProcessingActions && pendingActions.isEmpty },
                edit: { beginEditor(item: selection) }, copy: { beginCopy(sourceID: selection.id) },
                toggleFavorite: { toggleFavorite(selection) },
                delete: { deleteEvent(selection.id) },
                toggleSubtask: { toggleSubtask(ownerID: .event(selection.id), subtaskID: $0) },
                openLink: { store.openSavedLink($0, owner: .event(selection.id)) },
                openAttachment: { openAttachmentReader(.tile($0.id), ownerID: .event(selection.id)) },
                attachmentThumbnailURL: { await store.attachmentThumbnailURL($0, owner: .event(selection.id)) },
                showAttachments: { openAttachmentReader(.all, ownerID: .event(selection.id)) },
                attachmentEntryFocus: $attachmentEntryFocused, onboarding: onboarding
            )
            .id(selection.id)
            .modifier(detailMaterialTarget(.event(selection.id)))
        } else {
            noSelection
                .uiSmokeControl(id: "desktop.inspector")
        }
    }

    private func detailMaterialTarget(_ ownerID: SavedMaterialOwnerID) -> SavedMaterialTarget {
        SavedMaterialTarget(store: store, editorSession: editorSession, ownerID: ownerID, enabled: canMutate && !coversInspector,
                            targetSurface: "desktop.detail",
                            showText: { presentTextAttachment(ownerID: ownerID, text: $0) })
    }

    private func recordDetail(_ record: UndatedRecord) -> some View {
        let available = canMutate && !deletionIsPending(record.id, in: .records)
        return DesktopRecordDetail(
            record: record, search: search, canMutate: available,
            canReorder: available && !isProcessingActions && pendingActions.isEmpty,
            editorPresented: editorSession.desktopIsPresented,
            edit: { beginRecordEditor(recordID: record.id) }, delete: { deleteRecord(record.id) },
            toggleSubtask: { toggleSubtask(ownerID: .record(record.id), subtaskID: $0) },
            saveSubtaskOrder: { move, index in
                guard section == .records, selectedRecordID == record.id, canMutate,
                      !isProcessingActions, pendingActions.isEmpty else { return false }
                return await store.reorderSubtask(owner: .record(record.id), move: move, to: index)
            },
            openLink: { store.openSavedLink($0, owner: .record(record.id)) },
            openAttachment: { openAttachmentReader(.tile($0.id), ownerID: .record(record.id)) },
            attachmentThumbnailURL: { await store.attachmentThumbnailURL($0, owner: .record(record.id)) },
            showAttachments: { openAttachmentReader(.all, ownerID: .record(record.id)) },
            attachmentEntryFocus: $attachmentEntryFocused, onboarding: onboarding
        )
    }

    private var desktopCommandBar: some View {
        HStack(spacing: 12) {
            PlannerSectionPicker(selection: Binding(get: { browsingMoney ? .money : section }, set: selectSection),
                                 surface: "desktop")
                .disabled(!canBrowseSelection)
            if browsingMoney {
                Spacer(minLength: 12)
                MoneyDesktopSearchField(store: store.money, query: $moneyQuery, focus: $searchFocused,
                                        isEnabled: canBrowseSelection && !coversInspector, clear: resetMoneySearch)
                MoneyDesktopActions(store: store.money, isEnabled: canUseMoneyActions,
                    report: presentMoneyReport, add: { beginMoneyEditor(nil) })
            } else {
                plannerCommandControls
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.command-bar")
    }

    private var moneySearch: MoneyOperationSearch { MoneyOperationSearch(moneyQuery, locale: appPreferences.language.locale) }

    @ViewBuilder
    private var plannerCommandControls: some View {
        Picker(AppText.string("desktop.modeLabel"), selection: $mode) {
            ForEach(DesktopEventViewMode.allCases, id: \.self) { mode in
                Label(mode.title, systemImage: mode.systemImage)
                    .labelStyle(.iconOnly)
                    .help(mode.title)
                    .accessibilityLabel(mode.title)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 80)
        .accessibilityLabel(AppText.string("desktop.modeLabel"))
        .accessibilityIdentifier("desktop.mode")
        .uiSmokeControl(id: "desktop.mode", action: {
            mode = mode == .collection ? .feed : .collection
        }, value: { mode.rawValue })
        Spacer(minLength: 12)
        let searchTitle = section == .events ? AppText.string("desktop.search") : AppText.string("desktop.searchRecords")
        let searchHint = section == .events ? AppText.string("desktop.searchHint") : AppText.string("desktop.searchRecordsHint")
        TextField(searchTitle, text: query)
            .textFieldStyle(.roundedBorder)
            .frame(width: 180)
            .focused($searchFocused)
            .accessibilityLabel(searchTitle)
            .accessibilityHint(searchHint)
            .accessibilityIdentifier("desktop.search")
            .uiSmokeControl(id: "desktop.search", action: { searchFocused = true }, value: { query.wrappedValue })
            .disabled(hasQueuedEditor || store.isResolvingMaterials)
        if section == .events {
            eventCreationControls
        } else if !store.showsEmptyRecordList || !search.query.isEmpty {
            Button { beginRecordEditor() } label: {
                AuroraToolbarLabel(title: AppText.string("record.title"), systemImage: "plus", showsMenuIndicator: false)
            }
            .auroraToolbarAction()
            .keyboardShortcut("n", modifiers: .command)
            .accessibilityIdentifier("desktop.record.create")
            .uiSmokeControl(id: "desktop.record.create", action: { beginRecordEditor() })
            .disabled(!canMutate)
        }
    }

    @ViewBuilder private var eventCreationControls: some View {
        Button { beginEditor() } label: {
            AuroraToolbarLabel(title: AppText.string("event.title"), systemImage: "plus", showsMenuIndicator: false)
        }
        .auroraToolbarAction()
        .keyboardShortcut("n", modifiers: .command)
        .accessibilityIdentifier("desktop.create")
        .uiSmokeControl(id: "desktop.create", action: { beginEditor() })
        .disabled(!canMutate)
        Menu {
            Button(AppText.string("event.createToday")) { beginEditor(preset: .today(store.today)) }
            Button(AppText.string("event.createTomorrow")) { beginEditor(preset: .tomorrow(after: store.today)) }
            Button(AppText.string("event.chooseDateMenu")) {
                beginEditor(preset: .tomorrow(after: store.today), selectDate: true)
            }
            Divider()
            Button(weekCreationTitle(for: store.today) + "…", action: beginWeekDays)
                .accessibilityIdentifier("desktop.create-week")
        } label: {
            AuroraToolbarLabel(title: AppText.string("event.createDay"), systemImage: "calendar.badge.plus", showsMenuIndicator: true)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .auroraToolbarAction()
        .fixedSize()
        .accessibilityIdentifier("desktop.create-day")
        .uiSmokeControl(id: "desktop.create-week", action: beginWeekDays,
                        value: { weekCreationTitle(for: store.today) })
        .disabled(!canMutate)
    }

    private var footer: some View {
        let storage = !browsingMoney && section == .events
            ? AppText.string("desktop.localStorage") : AppText.string("panel.localStorage")
        return HStack(spacing: 16) {
            Label(storage, systemImage: "internaldrive")
                .font(.system(size: 11))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
            Spacer(minLength: 0)
            if onboarding.isAvailable {
                Button(action: openOnboardingHelp) {
                    Label(AppText.string("onboarding.help.title"), systemImage: "questionmark.circle")
                }
                .onboardingHelpButtonFocus($onboardingHelpFocused, onDesktop: true, activate: openOnboardingHelp)
                .disabled(!canPresentSettings)
            }
            Button(action: switchSurfaceToPanel) { Label(AppText.string("desktop.miniPanel"), systemImage: "menubar.rectangle") }
                .accessibilityIdentifier("desktop.panel")
                .uiSmokeControl(id: "desktop.panel", action: switchSurfaceToPanel)
                .disabled(!canSwitchToPanel)
            Button(action: presentSettings) { Label(AppText.string("settings.title"), systemImage: "gearshape") }
                .accessibilityIdentifier("desktop.settings")
                .keyboardShortcut(",", modifiers: .command)
                .uiSmokeControl(id: "desktop.settings", action: presentSettings)
                .disabled(!canPresentSettings)
        }
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(palette.timerSurface(for: colorScheme))
    }

    private var panelEditorBanner: some View {
        HStack {
            Label(editorSession.subtaskTransfer?.surface == .panel
                  ? AppText.string("desktop.pendingTransfer")
                  : AppText.string("desktop.pendingEditor"),
                  systemImage: editorSession.subtaskTransfer?.surface == .panel ? "arrowshape.turn.up.right" : "pencil")
                .font(.system(size: 12))
            Spacer()
            Button(editorSession.subtaskTransfer?.surface == .panel ? AppText.string("desktop.returnToTransfer") : AppText.string("desktop.returnToEditor"), action: showPanel)
        }
        .padding(12)
        .background(palette.accentSurface(for: colorScheme,
                                                  highContrast: accessibilitySettings.prefersHighContrast))
        .accessibilityIdentifier("desktop.editor-busy")
        .uiSmokeControl(id: "desktop.editor-busy")
    }

    private var noSelection: some View {
        VStack(spacing: 12) {
            if section == .events {
                Image(systemName: "calendar").font(.system(size: 28)).accessibilityHidden(true)
                Text(AppText.string("desktop.chooseEvent"))
                    .font(.custom("Georgia", size: 23))
            }
            Text(section == .events ? AppText.string("desktop.noSelection") : AppText.string("desktop.record.noSelection"))
                .font(.system(size: 13)).multilineTextAlignment(.center)
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surface(for: colorScheme, elevated: false,
                                            highContrast: accessibilitySettings.prefersHighContrast))
    }

    private func errorBanner(_ error: String, dismiss: (() -> Void)? = nil) -> some View {
        let dismiss = dismiss ?? { store.error = nil }
        return HStack(alignment: .top) {
            Text(error).font(.system(size: 12)).textSelection(.enabled)
            Spacer()
            Button(AppText.string("common.ok"), action: dismiss)
                .uiSmokeControl(id: "desktop.error.dismiss", action: dismiss)
        }
        .padding(12)
        .background(palette.materialErrorBackground(for: colorScheme))
        .accessibilityIdentifier("desktop.error")
        .uiSmokeControl(id: "desktop.error", value: { error })
    }

    private func reconcileSelection(_ visibleIDs: [UUID]) {
        selectedID = desktopSelection(current: selectedID, available: visibleIDs)
    }

    private func applyMoneyHandoff(_ request: MoneyHandoff.DesktopRequest?) {
        guard canBrowseSelection, let request, lastMoneyHandoffID != request.id else { return }
        lastMoneyHandoffID = request.id
        selectSection(.money)
        if let day = request.day {
            resetMoneySearch()
            searchFocused = false
            moneyDay = day
            moneyDayRevealID = request.id
        }
    }

    private func selectSection(_ nextSection: PlannerSection) {
        guard canBrowseSelection, (browsingMoney ? .money : section) != nextSection else { return }
        onboarding.abandonTip(on: .desktop)
        searchFocused = false
        browsingMoney = nextSection == .money
        switch nextSection {
        case .events:
            selectedEventID = desktopSelection(current: selectedEventID, available: collection.events.map(\.id))
        case .records:
            selectedRecordID = desktopSelection(current: selectedRecordID, available: recordCollection.map(\.id))
        case .money:
            if editorSession.subtaskTransfer?.surface == .desktop { editorSession.endSubtaskTransfer() }
            return
        }
        section = nextSection
    }

    private var canBeginMoneyTask: Bool {
        canBrowseSelection
            && !editorSession.hasActiveEditor && !isProcessingActions && pendingActions.isEmpty
    }

    private var canUseMoneyActions: Bool { browsingMoney && canBeginMoneyTask }

    private func beginMoneyEditor(_ operation: MoneyOperation?, defaultDay: Day? = nil) {
        guard canUseMoneyActions, store.money.canMutate, editorSession.beginDesktopEditor() else { return }
        editingMoney = operation
        moneyEditorDay = operation?.day ?? defaultDay ?? moneyDay ?? store.today
        presentedSheet = .moneyEditor
    }

    private func moneySaved(_ operation: MoneyOperation) {
        if !editingMoneySearchResult { moneyDay = operation.day }
        if onboardingEditorReturn != nil, moneySearch.isActive,
           moneySearch.matches(in: [operation], kind: moneySearchScope.kind).isEmpty {
            resetMoneySearch()
            moneyDayRevealID = operation.id
        }
        onboardingEditorReturn = nil
        onboardingFirstStepFocus = nil
        closeOnboardingHelp()
        onboarding.finishFirstSteps()
        dismissSheet()
    }

    private var editingMoneySearchResult: Bool {
        presentedSheet == .moneyEditor && editingMoney != nil && moneySearch.isActive
    }

    private func resetMoneySearch() {
        moneyQuery = ""
        moneySearchScope = .all
    }

    private func presentMoneyReport() {
        guard canUseMoneyActions, store.money.canMutate, editorSession.beginDesktopEditor() else { return }
        presentedSheet = .moneyReport
    }

    private func presentMoneyBalance() {
        guard canUseMoneyActions, store.money.canMutate, editorSession.beginDesktopEditor() else { return }
        presentedSheet = .moneyBalance
    }

    private func resetFilters() { query.wrappedValue = "" }

    private func openAttachmentReader(_ entry: DesktopAttachmentEntry, ownerID: SavedMaterialOwnerID) {
        guard presentedSheet == nil, canMutate, !isProcessingActions, pendingActions.isEmpty,
              section == ownerID.plannerSection, selectedID == ownerID.id,
              let owner = store.savedMaterialOwner(ownerID), let first = owner.attachments.first else { return }
        let attachmentID: UUID
        let origin: AttachmentPreviewOrigin
        switch entry {
        case let .tile(id):
            guard owner.attachments.contains(where: { $0.id == id }) else { return }
            attachmentID = id
            origin = .summary
        case .all:
            attachmentID = first.id
            origin = .library
        }
        searchFocused = false
        attachmentEntryFocused = nil
        attachmentEntry = entry
        attachmentPreview.open(owner: owner, attachmentID: attachmentID, origin: origin,
            resolveURL: { [store] attachment, _ in await store.attachmentThumbnailURL(attachment, owner: ownerID) })
    }

    private func closeAttachmentReader() {
        attachmentPreview.close()
    }

    private func presentSettings() {
        guard canPresentSettings else { return }
        presentedSheet = .settings
    }

    private func dismissSettings() {
        guard showingSettings, !store.isExportingDiagnostics, !store.isArchiving else { return }
        dismissSheet()
    }

    private func presentWhatsNewFromSettings() {
        guard showingSettings, !sheetIsClosing, !store.isExportingDiagnostics,
              !store.hasPendingPersistence else { return }
        showWhatsNewAfterSettings = true
        DiagnosticLog.shared.record("whats-new.settings-request")
        dismissSheet()
    }

    private func dismissSheet() {
        guard presentedSheet != nil, !sheetIsClosing else { return }
        sheetIsClosing = true
    }

    private func finishSheetDismissal() {
        let wasEditor = showingEditor
        let returnToMoneySearch = editingMoneySearchResult
        let presentWhatsNew = showWhatsNewAfterSettings
        DiagnosticLog.shared.record("whats-new.settings-dismissed requested=\(presentWhatsNew)")
        showWhatsNewAfterSettings = false
        presentedSheet = nil
        textAttachmentRequest = nil
        weekCreation = nil
        editing = nil
        editingRecord = nil
        editingMoney = nil
        moneyEditorDay = nil
        copying = nil
        sheetIsClosing = false
        if wasEditor {
            editorSession.endDesktopEditor()
            restoreOnboardingEditorOrigin()
        }
        if returnToMoneySearch { searchFocused = true }
        if presentWhatsNew {
            // SwiftUI calls onDismiss before AppKit detaches the parent's sheet.
            // Unwind that callback; the shared action still rechecks current admission.
            DispatchQueue.main.async { showWhatsNew() }
        }
    }

    private func openOnboardingHelp() {
        guard canPresentSettings else { return }
        onboardingFirstStepFocus = nil
        searchFocused = false
        onboarding.abandonTip(on: .desktop)
        onboardingHelpFocused = false
        showingOnboardingHelp = true
    }

    private func closeOnboardingHelp() {
        showingOnboardingHelp = false
        onboardingHelpState = OnboardingHelpState()
    }

    private func dismissOnboardingHelp() {
        closeOnboardingHelp()
        onboardingHelpFocused = true
    }

    private func replayOnboarding() {
        onboardingFirstStepFocus = OnboardingFirstStepFocusRequest(action: .countdown)
        closeOnboardingHelp()
        onboarding.replayFirstSteps(on: .desktop)
    }

    private func chooseOnboardingAction(_ action: OnboardingAction) {
        guard showingOnboardingHelp || showsFirstSteps, onboardingActions.contains(action) else { return }
        let origin = browsingMoney ? .money : section
        let firstStep = showingOnboardingHelp ? nil : action
        onboardingFirstStepFocus = nil
        switch action {
        case .countdown:
            browsingMoney = false
            section = .events
            beginEditor(preset: .tomorrow(after: store.today), selectDate: true)
        case .record:
            browsingMoney = false
            section = .records
            beginRecordEditor()
        case .money:
            guard store.money.canMutate else { return }
            browsingMoney = true
            beginMoneyEditor(nil, defaultDay: origin == .money ? nil : store.today)
        case .timer:
            guard canSwitchToPanel else { return }
            switchToPanel(.timerLesson {
                closeOnboardingHelp()
                onboarding.revealTimer()
            })
            return
        }
        if editorSession.desktopIsPresented {
            onboardingEditorReturn = OnboardingEditorReturn(section: origin, firstStep: firstStep)
        } else {
            restoreOnboardingSection(origin)
        }
    }

    private func restoreOnboardingEditorOrigin() {
        guard let editorReturn = onboardingEditorReturn else { return }
        onboardingEditorReturn = nil
        restoreOnboardingSection(editorReturn.section)
        if let firstStep = editorReturn.firstStep, onboarding.isOpen(on: .desktop) {
            onboardingFirstStepFocus = OnboardingFirstStepFocusRequest(action: firstStep)
        }
    }

    private func restoreOnboardingSection(_ origin: PlannerSection) {
        browsingMoney = origin == .money
        if origin != .money { section = origin }
    }

    private func switchSurfaceToPanel() {
        guard canSwitchToPanel else { return }
        switchToPanel(browsingMoney ? .money : .panel)
    }

    private func pasteTextAttachment() {
        guard !browsingMoney, !coversInspector, !(NSApp.keyWindow?.firstResponder is NSTextView), let selectedID,
              let text = NSPasteboard.general.string(forType: .string) else { return }
        presentTextAttachment(ownerID: section == .events ? .event(selectedID) : .record(selectedID), text: text)
    }

    private func presentTextAttachment(ownerID: SavedMaterialOwnerID, text: String) {
        guard canMutate, !isProcessingActions,
              ownerID.plannerSection == section,
              let owner = store.savedMaterialOwner(ownerID) else { return }
        guard owner.attachments.count < store.limits.attachmentsPerItem else {
            store.error = AppText.string("store.attachmentLimit", String(store.limits.attachmentsPerItem))
            return
        }
        guard editorSession.beginDesktopEditor() else { return }
        selectedID = owner.id
        textAttachmentRequest = TextAttachmentRequest(ownerID: ownerID, text: text)
        presentedSheet = .textAttachment
    }

    private func beginEditor(item: Countdown? = nil, preset: DayCreationPreset? = nil, selectDate: Bool = false) {
        guard section == .events, canMutate, editorSession.beginDesktopEditor() else { return }
        pendingActions.append(.edit(itemID: item?.id, preset: preset, selectDate: selectDate))
        processPendingActions()
    }

    private func beginCopy(sourceID: UUID) {
        guard section == .events, canMutate, editorSession.beginDesktopEditor() else { return }
        pendingActions.append(.copy(sourceID: sourceID))
        processPendingActions()
    }

    private func beginWeekDays() {
        guard section == .events, canMutate, let week = DayCreationWeek(today: store.today),
              editorSession.beginDesktopEditor() else { return }
        pendingActions.append(.week(week))
        processPendingActions()
    }

    private func presentWeekDays(_ week: DayCreationWeek) -> Bool {
        guard store.eventCreationIsAvailable, !store.hasPendingPersistence,
              editorSession.desktopIsPresented, !showingSettings, !showingEditor else { return false }
        weekCreation = week
        presentedSheet = .week
        return true
    }

    private func weekCreated(_ events: [Countdown]) {
        if !events.isEmpty { onboarding.finishFirstSteps() }
        eventQuery = ""
        if let event = events.first {
            selectedEventID = event.id
            weather.didSaveEvent(event, activeEvents: store.active)
        }
    }

    private func presentEditor(itemID: UUID?, preset: DayCreationPreset?, selectDate: Bool) -> Bool {
        guard store.eventCreationIsAvailable, !store.hasPendingPersistence,
              editorSession.desktopIsPresented, !showingSettings, !showingEditor else { return false }
        let latestItem: Countdown?
        if let itemID {
            guard let current = store.active.first(where: { $0.id == itemID }) else { return false }
            latestItem = current
        } else {
            latestItem = nil
        }
        editing = latestItem
        copying = nil
        dayPreset = preset
        selectDayDate = selectDate
        presentedSheet = .editor
        return true
    }

    private func presentCopy(sourceID: UUID) -> Bool {
        guard store.eventCreationIsAvailable, !store.hasPendingPersistence,
              editorSession.desktopIsPresented, !showingSettings, !showingEditor,
              let source = store.active.first(where: { $0.id == sourceID }) else { return false }
        editing = nil
        copying = source
        dayPreset = nil
        selectDayDate = false
        presentedSheet = .editor
        return true
    }

    private func eventSaved(_ event: Countdown) {
        if onboardingEditorReturn == nil || !collection.events.contains(where: { $0.id == event.id }) {
            eventQuery = ""
        }
        selectedEventID = event.id
        onboardingEditorReturn = nil
        onboardingFirstStepFocus = nil
        closeOnboardingHelp()
        onboarding.savedEvent(id: event.id, isNew: editing == nil, favoriteID: store.data.primaryID, on: .desktop)
        weather.didSaveEvent(event, activeEvents: store.active)
    }

    private func beginRecordEditor(recordID: UUID? = nil) {
        guard section == .records, canMutate else { return }
        if let recordID {
            guard selectedRecordID == recordID, !deletionIsPending(recordID, in: .records) else { return }
        }
        guard editorSession.beginDesktopEditor() else { return }
        pendingActions.append(.editRecord(recordID: recordID))
        processPendingActions()
    }

    private func presentRecordEditor(recordID: UUID?) -> Bool {
        guard section == .records, store.recordCreationIsAvailable, !store.hasPendingPersistence,
              editorSession.desktopIsPresented, !showingSettings, !showingEditor else { return false }
        if let recordID {
            guard let record = store.records.first(where: { $0.id == recordID }) else { return false }
            editingRecord = record
        } else {
            editingRecord = nil
        }
        presentedSheet = .recordEditor
        return true
    }

    private func recordSaved(_ record: UndatedRecord) {
        if onboardingEditorReturn == nil || !recordCollection.contains(where: { $0.id == record.id }) {
            recordQuery = ""
        }
        selectedRecordID = record.id
        onboardingEditorReturn = nil
        onboardingFirstStepFocus = nil
        closeOnboardingHelp()
        onboarding.savedRecord(id: record.id, firstTaskID: record.subtasks.first?.id,
                               hasCompletedTask: record.subtasks.contains(where: \.isCompleted), on: .desktop)
    }

    private func toggleFavorite(_ event: Countdown) {
        guard section == .events, canMutate else { return }
        pendingActions.append(.toggleFavorite(eventID: event.id))
        processPendingActions()
    }

    private func toggleSubtask(ownerID: SavedMaterialOwnerID, subtaskID: UUID) {
        guard section == ownerID.plannerSection, selectedID == ownerID.id, canMutate,
              !deletionIsPending(ownerID.id, in: section) else { return }
        pendingActions.append(.toggleSubtask(ownerID: ownerID, subtaskID: subtaskID))
        processPendingActions()
    }

    private func deletionIsPending(_ id: UUID, in scope: PlannerSection) -> Bool {
        if deletingItem?.section == scope, deletingItem?.id == id { return true }
        return pendingActions.contains { action in
            switch action {
            case let .delete(queuedID): scope == .events && queuedID == id
            case let .deleteRecord(queuedID): scope == .records && queuedID == id
            default: false
            }
        }
    }

    private func deleteEvent(_ eventID: UUID) {
        guard section == .events, selectedEventID == eventID, canMutate, !deletionIsPending(eventID, in: .events),
              store.active.contains(where: { $0.id == eventID }) else { return }
        pendingActions.append(.delete(eventID: eventID))
        processPendingActions()
    }

    private func deleteRecord(_ recordID: UUID) {
        guard section == .records, selectedRecordID == recordID, canMutate, !deletionIsPending(recordID, in: .records),
              store.records.contains(where: { $0.id == recordID }) else { return }
        pendingActions.append(.deleteRecord(recordID: recordID))
        processPendingActions()
    }

    private func processPendingActions() {
        guard !isProcessingActions, !pendingActions.isEmpty,
              !store.hasPendingPersistence, canDrainActions,
              !showingSettings, !showingEditor else { return }
        isProcessingActions = true
        Task { @MainActor in
            defer { isProcessingActions = false }
            while !pendingActions.isEmpty,
                  !store.hasPendingPersistence, canDrainActions,
                  !showingSettings, !showingEditor {
                let action = pendingActions.removeFirst()
                guard creationIsAvailable(in: action.section) else {
                    reportPendingActionFailure(in: action.section)
                    return
                }
                let succeeded: Bool
                switch action {
                case let .toggleSubtask(ownerID, subtaskID):
                    succeeded = await store.toggleSubtask(owner: ownerID, subtaskID: subtaskID)
                    if succeeded, case let .record(recordID) = ownerID,
                       store.records.first(where: { $0.id == recordID })?.subtasks
                           .contains(where: { $0.id == subtaskID && $0.isCompleted }) == true {
                        onboarding.learnedChecklist()
                    }
                case let .toggleFavorite(eventID):
                    guard store.active.contains(where: { $0.id == eventID }) else {
                        reportPendingActionFailure(in: .events)
                        return
                    }
                    let expectedID = store.data.primaryID == eventID ? nil : eventID
                    if expectedID == nil { await store.clearPrimary() }
                    else { await store.makePrimary(eventID) }
                    succeeded = store.data.primaryID == expectedID
                    if succeeded, expectedID != nil { onboarding.learnedFavorite() }
                case let .delete(eventID):
                    deletingItem = (.events, eventID)
                    succeeded = await store.delete(eventID)
                    deletingItem = nil
                case let .deleteRecord(recordID):
                    deletingItem = (.records, recordID)
                    succeeded = await store.deleteRecord(recordID)
                    deletingItem = nil
                case let .edit(itemID, preset, selectDate):
                    succeeded = presentEditor(itemID: itemID, preset: preset, selectDate: selectDate)
                case let .editRecord(recordID):
                    succeeded = presentRecordEditor(recordID: recordID)
                case let .copy(sourceID):
                    succeeded = presentCopy(sourceID: sourceID)
                case let .week(week):
                    succeeded = presentWeekDays(week)
                }
                if !succeeded {
                    reportPendingActionFailure(in: action.section)
                    return
                }
            }
        }
    }

    private func reportPendingActionFailure(in scope: PlannerSection) {
        let hadRemainingActions = !pendingActions.isEmpty
        pendingActions.removeAll()
        if editorSession.desktopIsPresented && !showingEditor {
            editorSession.endDesktopEditor()
            restoreOnboardingEditorOrigin()
        }
        let unavailable = scope == .events ? AppText.string("desktop.queuedTargetMissing") : AppText.string("record.error.unavailable")
        store.reportQueuedActionFailure(fallback: unavailable, hadRemainingActions: hadRemainingActions)
    }
}

private struct MoneyDesktopActions: View {
    @ObservedObject var store: MoneyStore
    let isEnabled: Bool
    let report: () -> Void
    let add: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: report) {
                AuroraToolbarLabel(title: AppText.string("money.report.action"),
                                   systemImage: "doc.text", showsMenuIndicator: false)
            }
            .auroraToolbarAction()
            .accessibilityIdentifier("desktop.money.report")
            .uiSmokeControl(id: "desktop.money.report", action: report)
            Button(action: add) {
                AuroraToolbarLabel(title: AppText.string("money.add"), systemImage: "plus", showsMenuIndicator: false)
            }
            .auroraToolbarAction()
            .keyboardShortcut("n", modifiers: .command)
            .accessibilityIdentifier("desktop.money.add")
            .uiSmokeControl(id: "desktop.money.add", action: add)
        }
        .disabled(!isEnabled || !store.canMutate)
    }
}

private extension SavedMaterialOwnerID {
    var plannerSection: PlannerSection {
        collection == .events ? .events : .records
    }
}
