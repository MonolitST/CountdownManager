import AppKit
import CountdownCore
import SwiftUI

struct MoneyEditorView: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var store: MoneyStore
    let operation: MoneyOperation?
    let today: Day
    let saved: (MoneyOperation) -> Void
    let close: () -> Void

    @State private var kind: MoneyOperation.Kind
    @State private var amount: String
    @State private var date: Date
    @State private var note: String
    @State private var deletionPhase = DeletionConfirmationPhase.closed
    @State private var showsDeletionFocus = false
    @State private var performingAction = false
    @State private var rejectedPaste = false
    @FocusState private var deletionFocus: DeletionConfirmationFocus?
    @FocusState private var noteFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    init(store: MoneyStore, operation: MoneyOperation?, defaultDay: Day, today: Day,
         saved: @escaping (MoneyOperation) -> Void, close: @escaping () -> Void) {
        self.store = store
        self.operation = operation
        self.today = today
        self.saved = saved
        self.close = close
        _kind = State(initialValue: operation?.kind ?? .expense)
        _amount = State(initialValue: operation.map { MoneyOperationPresentation.editableAmount($0.amount) } ?? "")
        _date = State(initialValue: min(operation?.day ?? defaultDay, today).date(calendar: MoneyLedger.civilCalendar))
        _note = State(initialValue: operation?.note ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(operation == nil ? AppText.string("money.add") : AppText.string("money.edit"))
                .font(.custom("Georgia", size: 21))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(height: 49)
                .accessibilityAddTraits(.isHeader)
            Divider()
            ScrollView {
                fields
                    .padding(16)
                    .disabled(deletionPhase != .closed || performingAction)
            }
            if let error = store.error {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(palette.destructive(for: colorScheme, highContrast: palette.highContrast))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("money.editor.error")
                    if store.isUnavailable {
                        Button(AppText.string("money.retry"), action: retryJournal)
                            .auroraSecondaryAction()
                            .accessibilityIdentifier("money.editor.retry")
                            .uiSmokeControl(id: "money.editor.retry", action: retryJournal)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            deletion
            Divider()
            actions
        }
        .background(AuroraPanelCanvas())
        .onExitCommand(perform: cancel)
        .onChange(of: amount) { _ in rejectedPaste = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("money.editor")
        .uiSmokeControl(id: "money.editor")
    }

    private var fields: some View {
        let calendar = MoneyLedger.civilCalendar
        return VStack(alignment: .leading, spacing: 13) {
            Picker(AppText.string("money.kind"), selection: $kind) {
                ForEach(MoneyOperation.Kind.allCases) { kind in
                    Text(MoneyOperationPresentation.kind(kind)).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .tint(palette.selectedSegment(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast))
            .labelsHidden()
            .accessibilityIdentifier("money.editor.kind")
            .uiSmokeControl(id: "money.editor.kind.income", action: { kind = .income }, value: { kind == .income ? "on" : "off" })
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel(AppText.string("money.amount"))
                HStack(spacing: 7) {
                    MoneyAmountField(text: $amount, submit: save, rejectPaste: { rejectedPaste = true })
                        .frame(height: 28)
                        .uiSmokeControl(id: "money.editor.amount", value: { amount })
                    Text("₽")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .accessibilityHidden(true)
                }
                if let amountError {
                    Text(amountError)
                        .font(.caption)
                        .foregroundStyle(palette.destructive(for: colorScheme, highContrast: palette.highContrast))
                        .accessibilityIdentifier("money.editor.amount-error")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel(AppText.string("money.day"))
                DatePicker(AppText.string("money.day"), selection: $date,
                           in: MoneyLedger.firstSupportedDay.date(calendar: calendar)...today.date(calendar: calendar),
                           displayedComponents: .date)
                    .labelsHidden()
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
                    .accessibilityIdentifier("money.editor.date")
                    .uiSmokeControl(id: "money.editor.date",
                                    value: { MoneyChartPoint.key(Day(date, calendar: calendar)) })
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel(AppText.string("money.note"))
                TextField(AppText.string("money.note"), text: $note,
                          prompt: Text(AppText.string("money.notePlaceholder")))
                    .textFieldStyle(.roundedBorder)
                    .focused($noteFocused)
                    .accessibilityIdentifier("money.editor.note")
                    .uiSmokeControl(id: "money.editor.note", action: { noteFocused = true }, value: { note })
                if !noteIsAllowed {
                    Text(AppText.string("money.noteTooLong", String(store.noteLimit)))
                        .font(.caption)
                        .foregroundStyle(palette.destructive(for: colorScheme, highContrast: palette.highContrast))
                }
            }
        }
    }

    private func fieldLabel(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var deletion: some View {
        if let operation, deletionPhase != .closed {
            DeletionConfirmationDisclosure(phase: deletionPhase, onRevealed: { id in
                if deletionPhase == .revealing(id) { deletionPhase = .ready(id) }
            }) {
                MoneyDeletionPrompt(operation: operation, controlPrefix: "money.editor.deletion",
                                    phase: deletionPhase, focus: $deletionFocus,
                                    showsFocus: $showsDeletionFocus, canConfirm: store.canMutate && !performingAction,
                                    cancel: { _ in cancelDeletion() }, confirm: remove)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 9) {
            if let operation {
                Button(role: .destructive, action: { requestDeletion(operation.id) }) {
                    Label(AppText.string("editor.delete"), systemImage: "trash")
                        .font(.system(size: 11))
                        .frame(minHeight: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .deletionConfirmationFocus($deletionFocus, equals: .trigger, showsEffect: $showsDeletionFocus,
                                           activate: { requestDeletion(operation.id) })
                .accessibilityIdentifier("money.editor.delete")
                .uiSmokeControl(id: "money.editor.delete", action: { requestDeletion(operation.id) })
                .disabled(performingAction || !store.canMutate || deletionPhase != .closed)
            }
            Spacer(minLength: 0)
            Button(AppText.string("common.cancel"), action: cancel)
                .auroraSecondaryAction()
                .accessibilityIdentifier("money.editor.cancel")
                .uiSmokeControl(id: "money.editor.cancel", action: cancel)
                .disabled(performingAction)
            Button(AppText.string("editor.save"), action: save)
                .auroraPrimaryAction()
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("money.editor.save")
                .uiSmokeControl(id: "money.editor.save", action: save)
                .disabled(!canSave)
        }
        .controlSize(.regular)
        .padding(.horizontal, 16)
        .frame(height: 58)
    }

    private var canSave: Bool {
        store.canMutate && !performingAction && deletionPhase == .closed
            && MoneyAmount.parse(amount) != nil && noteIsAllowed && Day(date, calendar: MoneyLedger.civilCalendar) <= today
    }

    private var allowedNoteLength: Int { max(store.noteLimit, operation?.note.count ?? 0) }

    private var noteIsAllowed: Bool { note.count <= allowedNoteLength }

    private var amountError: String? {
        if rejectedPaste { return AppText.string("money.amount.paste") }
        guard !amount.isEmpty, !amount.hasSuffix(","), !amount.hasSuffix("."),
              MoneyAmount.parse(amount) == nil else { return nil }
        return AppText.string("money.amount.invalid")
    }

    private func retryJournal() {
        guard store.isUnavailable, !performingAction else { return }
        Task { await store.load() }
    }

    private func save() {
        guard canSave, let cents = MoneyAmount.parse(amount),
              let entry = try? MoneyOperation(id: operation?.id ?? UUID(), kind: kind, day: Day(date, calendar: MoneyLedger.civilCalendar),
                                              amount: cents, note: note, maximumNoteLength: allowedNoteLength) else { return }
        let write = if let operation { store.update(entry, replacing: operation) } else { store.insert(entry) }
        guard let write else { return }
        performingAction = true
        Task { @MainActor in
            let didSave = await write.value
            performingAction = false
            if didSave { saved(entry) }
        }
    }

    private func requestDeletion(_ id: UUID) {
        guard store.canMutate, !performingAction, deletionPhase == .closed else { return }
        showsDeletionFocus = DeletionConfirmationFocus.keyboardEventIsCurrent
        deletionPhase = .revealing(id)
    }

    private func cancelDeletion() {
        guard !performingAction else { return }
        deletionPhase = .closed
        showsDeletionFocus = DeletionConfirmationFocus.keyboardEventIsCurrent
        deletionFocus = .trigger
    }

    private func remove(_ id: UUID) {
        guard let operation, operation.id == id, deletionPhase == .ready(id),
              !performingAction, let write = store.remove(operation) else { return }
        performingAction = true
        Task { @MainActor in
            let removed = await write.value
            performingAction = false
            if removed { close() }
        }
    }

    private func cancel() {
        guard !performingAction else { return }
        if deletionPhase == .closed { close() }
        else { cancelDeletion() }
    }
}

struct MoneyBalanceEditorView: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var store: MoneyStore
    let close: () -> Void
    private let isAdjustment: Bool

    @State private var amount: String
    @State private var performingAction = false
    @State private var rejectedPaste = false
    @Environment(\.colorScheme) private var colorScheme

    init(store: MoneyStore, close: @escaping () -> Void) {
        self.store = store
        self.close = close
        let currentBalance = store.currentBalance
        isAdjustment = currentBalance != nil
        _amount = State(initialValue: Self.initialAmount(currentBalance))
    }

    private static func initialAmount(_ currentBalance: Decimal?) -> String {
        guard let currentBalance else { return "" }
        let format = Decimal.FormatStyle(locale: AppText.language.locale)
            .grouping(.never).precision(.fractionLength(0...2))
        let text = (currentBalance / 100).formatted(format)
        // The live total can exceed the supported checkpoint amount after adding transactions.
        return MoneyAmount.parseBalance(text) == nil ? "" : text
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(isAdjustment ? AppText.string("money.balance.adjustTitle") : AppText.string("money.balance.setTitle"))
                .font(.custom("Georgia", size: 21))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(height: 49)
                .accessibilityAddTraits(.isHeader)
            Divider()
            ScrollView {
                fields
                    .padding(16)
            }
            Divider()
            HStack(spacing: 9) {
                Spacer(minLength: 0)
                Button(AppText.string("common.cancel"), action: cancel)
                    .auroraSecondaryAction()
                    .accessibilityIdentifier("money.balance.editor.cancel")
                    .uiSmokeControl(id: "money.balance.editor.cancel", action: cancel)
                    .disabled(performingAction)
                Button(AppText.string("editor.save"), action: save)
                    .auroraPrimaryAction()
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("money.balance.editor.save")
                    .uiSmokeControl(id: "money.balance.editor.save", action: save)
                    .disabled(!canSave)
            }
            .controlSize(.regular)
            .padding(.horizontal, 16)
            .frame(height: 58)
        }
        .background(AuroraPanelCanvas())
        .onExitCommand(perform: cancel)
        .onChange(of: amount) { _ in rejectedPaste = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("money.balance.editor")
        .uiSmokeControl(id: "money.balance.editor")
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isAdjustment ? AppText.string("money.balance.adjustMessage") : AppText.string("money.balance.setMessage"))
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Text(AppText.string("money.balance.amount"))
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityHidden(true)
                HStack(spacing: 7) {
                    MoneyAmountField(text: $amount, mode: .balance, submit: save, cancel: cancel,
                                     rejectPaste: { rejectedPaste = true })
                        .frame(height: 28)
                        .uiSmokeControl(id: "money.balance.editor.amount", value: { amount })
                    Text("₽")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .accessibilityHidden(true)
                }
                .disabled(performingAction || !store.canMutate)
            }
            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(palette.destructive(for: colorScheme, highContrast: palette.highContrast))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("money.balance.editor.error")
                    .uiSmokeControl(id: "money.balance.editor.error", value: { error })
            }
            if store.isUnavailable {
                let retry: () -> Void = { Task { await store.load() } }
                Button(AppText.string("money.retry"), action: retry)
                    .auroraSecondaryAction()
                    .accessibilityIdentifier("money.balance.editor.retry")
                    .uiSmokeControl(id: "money.balance.editor.retry", action: retry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var errorMessage: String? {
        if let error = store.error { return error }
        if rejectedPaste { return AppText.string("money.balance.invalid") }
        guard !amount.isEmpty, amount != "-", amount != "−", !amount.hasSuffix(","), !amount.hasSuffix("."),
              MoneyAmount.parseBalance(amount) == nil else { return nil }
        return AppText.string("money.balance.invalid")
    }

    private var canSave: Bool {
        store.canMutate && !performingAction && MoneyAmount.parseBalance(amount) != nil
    }

    private func cancel() {
        if !performingAction { close() }
    }

    private func save() {
        guard canSave, let cents = MoneyAmount.parseBalance(amount), let write = store.setBalance(cents) else { return }
        performingAction = true
        Task { @MainActor in
            let didSave = await write.value
            performingAction = false
            if didSave { close() }
        }
    }
}

private struct MoneyAmountField: NSViewRepresentable {
    enum Mode {
        case operation, balance

        var identifier: String { self == .balance ? "money.balance.editor.amount" : "money.editor.amount" }
        var label: String { self == .balance ? AppText.string("money.balance.amount") : AppText.string("money.amount") }

        func permits(_ text: String) -> Bool {
            self == .balance ? MoneyAmount.permitsBalanceDraft(text) : MoneyAmount.permitsDraft(text)
        }

        func parses(_ text: String) -> Bool {
            self == .balance ? MoneyAmount.parseBalance(text) != nil : MoneyAmount.parse(text) != nil
        }
    }

    @Binding var text: String
    var mode: Mode = .operation
    let submit: () -> Void
    var cancel: (() -> Void)?
    let rejectPaste: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, submit: submit, cancel: cancel) }

    func makeNSView(context: Context) -> MoneyAmountTextField {
        let field = MoneyAmountTextField(frame: .zero)
        field.cell = MoneyAmountCell(textCell: "")
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        field.lineBreakMode = .byClipping
        field.usesSingleLineMode = true
        field.isEditable = true
        field.isSelectable = true
        field.delegate = context.coordinator
        field.setAccessibilityIdentifier(mode.identifier)
        return field
    }

    func updateNSView(_ field: MoneyAmountTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.submit = submit
        context.coordinator.cancel = cancel
        field.placeholderString = AppText.string("money.amountPlaceholder")
        field.setAccessibilityLabel(mode.label)
        field.isEnabled = isEnabled
        if let cell = field.cell as? MoneyAmountCell {
            cell.mode = mode
            cell.rejectPaste = rejectPaste
        }
        // While the field editor owns a selection, a SwiftUI refresh must leave it untouched.
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var submit: () -> Void
        var cancel: (() -> Void)?

        init(text: Binding<String>, submit: @escaping () -> Void, cancel: (() -> Void)?) {
            self.text = text
            self.submit = submit
            self.cancel = cancel
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let value = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
            if text.wrappedValue != value { text.wrappedValue = value }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                submit()
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)), let cancel {
                cancel()
                return true
            }
            return false
        }
    }
}

private final class MoneyAmountTextField: NSTextField {
    private var focusedOnOpen = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !focusedOnOpen else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, self.isEnabled, !self.focusedOnOpen else { return }
            self.focusedOnOpen = true
            self.selectText(nil)
        }
    }
}

private final class MoneyAmountCell: NSTextFieldCell {
    var mode: MoneyAmountField.Mode = .operation {
        didSet { amountEditor.mode = mode }
    }
    var rejectPaste: () -> Void = {} {
        didSet { amountEditor.rejectPaste = rejectPaste }
    }

    private lazy var amountEditor: MoneyAmountTextView = {
        let editor = MoneyAmountTextView(frame: .zero)
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? { amountEditor }
}

private final class MoneyAmountTextView: NSTextView {
    var mode: MoneyAmountField.Mode = .operation
    var rejectPaste: () -> Void = {}

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let replacementString {
            guard let draft = proposedText(replacing: affectedCharRange, with: replacementString),
                  mode.permits(draft) else { return false }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let range = selectedRange()
        guard let text = pboard.string(forType: .string),
              let draft = proposedText(replacing: range, with: text), mode.parses(draft) else {
            rejectPaste()
            return false
        }
        insertText(text, replacementRange: range)
        return true
    }

    private func proposedText(replacing range: NSRange, with replacement: String) -> String? {
        let original = string as NSString
        guard range.location <= original.length, range.length <= original.length - range.location else { return nil }
        return original.replacingCharacters(in: range, with: replacement)
    }
}
