import AppKit
import Combine
import CountdownCore
import SwiftUI

enum MoneyOperationPresentation {
    static func kind(_ kind: MoneyOperation.Kind) -> String {
        kind == .expense ? AppText.string("money.expense") : AppText.string("money.income")
    }

    static func title(_ operation: MoneyOperation) -> String {
        operation.note.isEmpty ? kind(operation.kind) : operation.note
    }

    static func signedAmount(_ operation: MoneyOperation, locale: Locale) -> String {
        let amount = MoneyAmount.format(operation.kind == .expense ? -operation.amount : operation.amount, locale: locale)
        return operation.kind == .income ? "+" + amount : amount
    }

    static func incomeInk(for scheme: ColorScheme, highContrast: Bool) -> Color {
        if scheme == .dark {
            return highContrast ? Color(red: 181.0 / 255, green: 231.0 / 255, blue: 191.0 / 255)
                : Color(red: 158.0 / 255, green: 208.0 / 255, blue: 170.0 / 255)
        }
        return highContrast ? Color(red: 35.0 / 255, green: 74.0 / 255, blue: 53.0 / 255)
            : Color(red: 50.0 / 255, green: 99.0 / 255, blue: 73.0 / 255)
    }

    static func editableAmount(_ minorUnits: Int64) -> String {
        let fractional = minorUnits % 100
        guard fractional != 0 else { return String(minorUnits / 100) }
        return "\(minorUnits / 100)\(AppText.language.locale.decimalSeparator ?? ".")\(fractional < 10 ? "0" : "")\(fractional)"
    }

    static func date(_ day: Day, locale: Locale, includeYear: Bool = true) -> String {
        let style = dateFormat(locale).month(.wide).day()
        return day.date(calendar: MoneyLedger.civilCalendar).formatted(includeYear ? style.year() : style)
    }

    static func month(_ month: MoneyMonth, locale: Locale) -> String {
        month.firstDay.date(calendar: MoneyLedger.civilCalendar).formatted(dateFormat(locale).month(.wide).year())
    }

    static func monthName(_ month: MoneyMonth, locale: Locale) -> String {
        month.firstDay.date(calendar: MoneyLedger.civilCalendar).formatted(dateFormat(locale).month(.wide))
    }

    static func abbreviatedMonth(_ month: MoneyMonth, locale: Locale) -> String {
        month.firstDay.date(calendar: MoneyLedger.civilCalendar).formatted(dateFormat(locale).month(.abbreviated))
    }

    static func abbreviatedDate(_ day: Day, locale: Locale) -> String {
        day.date(calendar: MoneyLedger.civilCalendar).formatted(dateFormat(locale).month(.abbreviated).day())
    }

    static func countLabel(_ count: Int, locale: Locale) -> String {
        let noun: String
        switch AppText.pluralCategory(count) {
        case .one: noun = AppText.string("money.report.count.one")
        case .few: noun = AppText.string("money.report.count.few")
        case .many: noun = AppText.string("money.report.count.many")
        }
        return AppText.string("event.count.label", count.formatted(.number.locale(locale)), noun)
    }

    private static func dateFormat(_ locale: Locale) -> Date.FormatStyle {
        let calendar = MoneyLedger.civilCalendar
        return Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}

struct MoneyPanelView: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var store: MoneyStore
    let today: Day
    let canMutate: Bool
    let add: () -> Void
    let edit: (MoneyOperation) -> Void
    let editBalance: () -> Void
    let editingBalance: Bool
    var historicalOperationID: UUID?
    var openHistoricalDay: (Day) -> Void = { _ in }
    var dismissals: AnyPublisher<Void, Never>?

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @FocusState private var addFocused: Bool
    @State private var balanceFocusPending = false

    var body: some View {
        journalContent
            .onChange(of: editingBalance) { balanceFocusPending = !$0 }
    }

    @ViewBuilder private var journalContent: some View {
        if store.isLoading || store.isUnavailable {
            MoneyJournalStatus(store: store)
        } else {
            let rows = store.operations.filter { $0.day == today }
            VStack(alignment: .leading, spacing: 10) {
                summary(MoneyTotals(rows))
                historicalEntry
                MoneyWriteError(store: store)
                Text(AppText.string("money.transactionsToday"))
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                MoneyOperationList(store: store, operations: rows, surface: .mini,
                                   canMutate: canMutate, edit: edit, focusAfterLastDelete: { addFocused = true },
                                   dismissals: dismissals)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("panel.money")
            .uiSmokeControl(id: "panel.money")
        }
    }

    private func summary(_ totals: MoneyTotals) -> some View {
        let highContrast = accessibilitySettings.prefersHighContrast
        let accent = palette.accent(for: colorScheme, highContrast: highContrast)
        let label = AppText.string("money.add")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 4) {
                MoneyBalanceHeading(amount: store.currentBalance, surface: .mini, canEdit: canMutate && store.canMutate,
                                    isEditing: editingBalance, focusPending: $balanceFocusPending, edit: editBalance)
                Button(action: add) {
                    Image(systemName: "plus")
                        .frame(width: 31, height: 31)
                        .foregroundStyle(palette.onAccent(for: colorScheme, highContrast: palette.highContrast))
                        .background(accent, in: RoundedRectangle(cornerRadius: AuroraInstrument.controlCornerRadius))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($addFocused)
                .help(label)
                .accessibilityLabel(label)
                .accessibilityIdentifier("panel.money.add")
                .uiSmokeControl(id: "panel.money.add", action: add)
                .disabled(!canMutate || !store.canMutate)
            }
            Divider()
            HStack(alignment: .top, spacing: 12) {
                MoneyMetric(label: AppText.string("money.spentToday"), amount: totals.expenses,
                            identifier: "panel.money.spent", flexible: true)
                MoneyMetric(label: AppText.string("money.receivedToday"), amount: totals.income,
                            color: totals.income > 0
                                ? palette.incomeInk(for: colorScheme, highContrast: highContrast) : nil,
                            identifier: "panel.money.received", flexible: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(palette.stroke(for: colorScheme, highContrast: highContrast))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var historicalEntry: some View {
        if let historicalOperationID, let operation = store.operations.first(where: { $0.id == historicalOperationID }),
           operation.day < today {
            let date = MoneyOperationPresentation.date(operation.day, locale: locale, includeYear: operation.day.year != today.year)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(AppText.string("money.savedHistorical", date))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(AppText.string("money.openHistorical")) { openHistoricalDay(operation.day) }
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.accentInk(
                        for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast
                    ))
                    .accessibilityIdentifier("panel.money.historical.open")
                    .uiSmokeControl(id: "panel.money.historical.open", action: { openHistoricalDay(operation.day) })
                    .disabled(!canMutate)
            }
            .font(.system(size: 11))
            .padding(8)
            .background(palette.accentSurface(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast),
                        in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

struct MoneyDesktopSearchField: View {
    @ObservedObject var store: MoneyStore
    @Binding var query: String
    let focus: FocusState<Bool>.Binding
    let isEnabled: Bool
    let clear: () -> Void

    var body: some View {
        let title = AppText.string("money.search.placeholder")
        HStack(spacing: 4) {
            TextField(title, text: $query)
                .textFieldStyle(.roundedBorder)
                .focused(focus)
                .accessibilityLabel(title)
                .accessibilityHint(AppText.string("money.search.hint"))
                .accessibilityIdentifier("desktop.money.search")
                .uiSmokeControl(id: "desktop.money.search", action: { focus.wrappedValue = true }, value: { query })
            AuroraSymbolAction(symbolName: "xmark.circle.fill", surface: .desktop, tone: .secondary,
                               accessibilityLabel: AppText.string("common.clear"), action: clearAndFocus)
                .help(AppText.string("common.clear"))
                .accessibilityIdentifier("desktop.money.search.clear")
                .uiSmokeControl(id: "desktop.money.search.clear", action: clearAndFocus)
                .disabled(query.isEmpty)
                .opacity(query.isEmpty ? 0 : 1)
                .accessibilityHidden(query.isEmpty)
        }
        .frame(width: 212)
        .disabled(!isEnabled || store.isLoading || store.isUnavailable)
    }

    private func clearAndFocus() {
        clear()
        focus.wrappedValue = true
    }
}

enum MoneySearchScope: String, CaseIterable, Identifiable {
    case all, expense, income

    var id: Self { self }

    var kind: MoneyOperation.Kind? {
        switch self {
        case .all: nil
        case .expense: .expense
        case .income: .income
        }
    }

    var title: String {
        switch self {
        case .all: AppText.string("money.search.all")
        case .expense: AppText.string("money.search.expenses")
        case .income: AppText.string("money.search.income")
        }
    }
}

struct MoneyDesktopView: View {
    @Environment(\.countdownPalette) private var palette
    private enum ChartMode: String, CaseIterable, Identifiable {
        case expenses, history

        var id: Self { self }

        var title: String {
            switch self {
            case .expenses: AppText.string("money.chart.expenses")
            case .history: AppText.string("money.history.title")
            }
        }
    }

    @ObservedObject var store: MoneyStore
    let today: Day
    let canMutate: Bool
    @Binding var selectedDay: Day?
    let dayRevealID: UUID?
    let edit: (MoneyOperation) -> Void
    let editBalance: () -> Void
    let editingBalance: Bool
    var dismissals: AnyPublisher<Void, Never>?
    let search: MoneyOperationSearch
    @Binding var searchScope: MoneySearchScope
    let showsGuidance: Bool
    let canResize: Bool
    let guidance: () -> AnyView

    private enum MapMode: String { case dates, names }

    @State private var mapMode = MapMode.dates
    @State private var selectedGroup: MoneyNameGroup.ID?
    @State private var period = MoneyPeriod.sevenDays
    @State private var chartMonth: MoneyMonth?
    @State private var showsDailySpending = false
    @State private var chartMode = ChartMode.expenses
    @State private var hasOpenedHistory = false
    @State private var historyRange = MoneyHistoryRange.all
    @State private var historyRevealMonth: MoneyMonth?
    @State private var historyShowsExpenses = true
    @State private var historyShowsIncome = true
    @State private var datePickerIdentity = 0
    @State private var lastDatePickerEdit: Day?
    @State private var balanceFocusPending = false
    @FocusState private var datePickerFocused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private var currentDay: Day { min(selectedDay ?? today, today) }
    private var start: Day { period.firstDay(through: today, operations: store.operations) }
    private var chartIsMonthly: Bool { period.usesMonthlyBuckets && chartMonth == nil }
    private var journalNeedsAttention: Bool { store.isLoading || store.isUnavailable }
    private var segmentedPickerTint: Color {
        palette.selectedSegment(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
    }

    var body: some View {
        Group {
            if journalNeedsAttention && !showsGuidance {
                MoneyJournalStatus(store: store)
            } else {
                VStack(spacing: 0) {
                    if !journalNeedsAttention {
                        MoneyBalanceHeading(amount: store.currentBalance, surface: .desktop, canEdit: canMutate && store.canMutate,
                                            isEditing: editingBalance, focusPending: $balanceFocusPending, edit: editBalance)
                            .padding(.horizontal, 23)
                            .padding(.vertical, 10)
                            .background(palette.surface(for: colorScheme, elevated: false,
                                                                highContrast: accessibilitySettings.prefersHighContrast))
                        Divider()
                    }
                    splitContent
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money")
        .uiSmokeControl(id: "desktop.money")
        // The split view and its selection observer disappear during conflict recovery.
        .onChange(of: journalNeedsAttention) { unavailable in
            if unavailable { selectedGroup = nil }
        }
        .onChange(of: editingBalance) { balanceFocusPending = !$0 }
        .onChange(of: showsGuidance) { showing in
            if showing {
                selectedGroup = nil
                endDateEditing()
            }
        }
        .onChange(of: search.isActive) { active in
            if active {
                selectedGroup = nil
                endDateEditing()
            }
        }
        .onChange(of: selectedDay) { change in
            if let change { synchronizeChartMonth(with: change) }
        }
        .onChange(of: dayRevealID) { _ in
            changeChartMode(.expenses)
            selectedGroup = nil
            showsDailySpending = false
            selectDay(currentDay)
        }
        .onChange(of: currentDay) { day in
            revealSelectedHistoryMonth(day)
            if day < start { showsDailySpending = false }
            guard let lastEdit = lastDatePickerEdit, day != lastEdit else { return }
            // A native date segment can retain its last edit after an external date change.
            lastDatePickerEdit = nil
            datePickerIdentity &+= 1
        }
        .onChange(of: start) { first in
            if let chartMonth, chartMonth.firstDay < first {
                self.chartMonth = nil
                showsDailySpending = false
            }
            if currentDay < first { showsDailySpending = false }
        }
        .onChange(of: store.operations) { _ in revealSelectedHistoryMonth(currentDay) }
        .onChange(of: today) { day in
            if let selectedDay, selectedDay > day { self.selectedDay = nil }
            if let chartMonth, chartMonth.firstDay > day || chartMonth.firstDay < start {
                self.chartMonth = nil
                showsDailySpending = false
            }
            if currentDay < start { showsDailySpending = false }
            revealSelectedHistoryMonth(currentDay)
        }
    }

    private var showsPeriodGroups: Bool { period != .today && mapMode == .names }

    private var splitContent: some View {
        let first = start
        let operations = store.operations.filter { first <= $0.day && $0.day <= today }
        let groups = showsPeriodGroups ? MoneyNameGroup.groups(operations) : []
        let selection = selectedGroup.flatMap { id in groups.first { $0.id == id } }
        return HSplitView {
            Group {
                if journalNeedsAttention { MoneyJournalStatus(store: store) }
                else { overview(first: first, operations: operations, groups: groups) }
            }
            .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .background { DesktopDividerAnchor(target: .money) }
            .uiSmokeControl(id: "desktop.money.overview")
            ZStack {
                if !journalNeedsAttention {
                    Group {
                        if search.isActive {
                            searchInspector
                        } else if chartMode == .history {
                            historyInspector(for: MoneyMonth(currentDay))
                                .id(MoneyMonth(currentDay))
                        } else if let selection {
                            groupInspector(selection, from: first)
                        } else {
                            inspector
                        }
                    }
                        .opacity(showsGuidance ? 0 : 1)
                        .disabled(showsGuidance)
                        .allowsHitTesting(!showsGuidance)
                        .accessibilityHidden(showsGuidance)
                }
                if showsGuidance { guidance() }
            }
            .frame(minWidth: 280, idealWidth: 340, maxWidth: 440, maxHeight: .infinity)
        }
        .overlay { DesktopDividerGrip(target: .money, isEnabled: canResize) }
        .onChange(of: selection?.id) { id in
            if id == nil { selectedGroup = nil }
        }
    }

    private func overview(first: Day, operations: [MoneyOperation], groups: [MoneyNameGroup]) -> some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 515
            VStack(alignment: .leading, spacing: 0) {
                chartModePicker
                    .padding(.horizontal, 23)
                    .padding(.top, compact ? 11 : 23)
                    .padding(.bottom, compact ? 8 : 13)
                ZStack {
                    MoneyChartViewport(store: store, compact: compact, isActive: chartMode == .expenses,
                                       scope: ChartMode.expenses.rawValue) {
                        expenseOverview(compact: compact, first: first, operations: operations, groups: groups)
                    }
                    if hasOpenedHistory {
                        MoneyChartViewport(store: store, compact: compact, isActive: chartMode == .history,
                                           scope: ChartMode.history.rawValue) {
                            historyOverview
                        }
                    }
                }
            }
        }
    }

    private var historyOverview: some View {
        let history = MoneyMonthlyHistory(operations: store.operations, today: today, range: historyRange, revealing: historyRevealMonth)
        return MoneyMonthlyHistoryChart(points: history.points, selectedMonth: MoneyMonth(currentDay), today: today,
                                       range: historyRange, showsExpenses: $historyShowsExpenses, showsIncome: $historyShowsIncome,
                                       changeRange: changeHistoryRange, endDateEditing: endDateEditing, select: selectHistoryMonth)
    }

    private var chartModePicker: some View {
        Picker(AppText.string("money.chart.mode"), selection: Binding(get: { chartMode }, set: changeChartMode)) {
            ForEach(ChartMode.allCases) { mode in Text(mode.title).tag(mode) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .tint(segmentedPickerTint)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("desktop.money.chart.mode")
        .uiSmokeControl(id: "desktop.money.chart.mode")
        .uiSmokeControl(id: "desktop.money.chart.expenses", action: { changeChartMode(.expenses) }, value: { chartMode.rawValue })
        .uiSmokeControl(id: "desktop.money.chart.history", action: { changeChartMode(.history) }, value: { chartMode.rawValue })
    }

    @ViewBuilder private func expenseOverview(compact: Bool, first: Day, operations: [MoneyOperation], groups: [MoneyNameGroup]) -> some View {
        let points = period == .today ? [] : chartPoints(from: first, operations: operations)
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    periodHeading(compact: compact)
                    Spacer(minLength: 12)
                    segmentedPeriodPicker
                }
                VStack(alignment: .leading, spacing: 8) {
                    periodHeading(compact: compact)
                    ViewThatFits(in: .horizontal) {
                        segmentedPeriodPicker
                        segmentedPeriodPicker.controlSize(.small)
                        periodPicker.pickerStyle(.menu)
                    }
                }
            }
            .uiSmokeControl(id: "desktop.money.period.today", action: { changePeriod(.today) }, value: { period.rawValue })
            .uiSmokeControl(id: "desktop.money.period.sevenDays", action: { changePeriod(.sevenDays) })
            .uiSmokeControl(id: "desktop.money.period.thirtyDays", action: { changePeriod(.thirtyDays) })
            .uiSmokeControl(id: "desktop.money.period.threeMonths", action: { changePeriod(.threeMonths) })
            .uiSmokeControl(id: "desktop.money.period.sixMonths", action: { changePeriod(.sixMonths) })
            .uiSmokeControl(id: "desktop.money.period.twelveMonths", action: { changePeriod(.twelveMonths) })
            .uiSmokeControl(id: "desktop.money.period.all", action: { changePeriod(.all) })
            Text(periodRange(from: first))
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
        }
        periodTotals(MoneyTotals(operations), compact: compact)
        if period == .today {
            MoneyTodayChart(operations: operations) {
                endDateEditing()
                selectDay(today)
            }
        } else {
            MoneyExpenseChart(points: points, currentDay: currentDay, isMonthly: chartIsMonthly,
                              expandedMonth: chartMonth, allowsHorizontalMonthScrolling: period == .all && chartIsMonthly,
                              compact: compact, select: selectPoint, back: returnToMonths)
        }
        let day = spendingDay(from: first)
        // A drilled month and its days share one Back position. The picker applies to the whole period.
        if day == nil && chartMonth == nil { mapModePicker }
        spendingTiles(points: points, operations: operations, day: day, groups: groups, first: first)
    }

    private func spendingDay(from first: Day) -> Day? {
        if period == .today { return today }
        return showsDailySpending && !chartIsMonthly && currentDay >= first ? currentDay : nil
    }

    private var mapModePicker: some View {
        Picker(AppText.string("money.spending.mode"), selection: Binding(get: { mapMode }, set: changeMapMode)) {
            Text(AppText.string("money.spending.byDate")).tag(MapMode.dates)
            Text(AppText.string("money.spending.byOperation")).tag(MapMode.names)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .tint(segmentedPickerTint)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("desktop.money.spending.mode")
        .uiSmokeControl(id: "desktop.money.spending.dates", action: { changeMapMode(.dates) }, value: { mapMode.rawValue })
        .uiSmokeControl(id: "desktop.money.spending.names", action: { changeMapMode(.names) }, value: { mapMode.rawValue })
    }

    private func changeMapMode(_ mode: MapMode) {
        endDateEditing()
        selectedGroup = nil
        mapMode = mode
        chartMonth = nil
        showsDailySpending = false
    }

    private func spendingTiles(points: [MoneyChartPoint], operations: [MoneyOperation], day: Day?,
                               groups: [MoneyNameGroup], first: Day) -> some View {
        let scope: MoneySpendingTiles.Scope
        let entries: [MoneySpendingTiles.Entry]
        if let day {
            scope = .operations(day)
            entries = MoneyNameGroup.groups(operations.filter { $0.day == day }).map(groupEntry)
        } else if showsPeriodGroups {
            scope = .names(periodRange(from: first))
            entries = groups.map(groupEntry)
        } else {
            scope = chartIsMonthly ? .months : .days(chartMonth)
            entries = points.flatMap(spendingEntries)
        }
        return MoneySpendingTiles(scope: scope, entries: entries, currentDay: currentDay, select: selectSpendingBucket,
                                  back: returnFromSpendingDetail,
                                  canGoBack: chartMonth != nil || (showsDailySpending && day != nil),
                                  allowsGroupSelection: !search.isActive && !showsGuidance,
                                  selectedGroup: selectedGroup, selectGroup: selectGroup)
    }

    private func groupEntry(_ group: MoneyNameGroup) -> MoneySpendingTiles.Entry {
        .init(subject: .group(group), kind: group.kind, title: group.title, shortTitle: group.title, amount: group.amount)
    }

    private func selectGroup(_ id: MoneyNameGroup.ID) {
        guard showsPeriodGroups, !search.isActive, !showsGuidance else { return }
        endDateEditing()
        selectedGroup = id
    }

    private func spendingEntries(_ point: MoneyChartPoint) -> [MoneySpendingTiles.Entry] {
        guard point.expenses > 0 || point.income > 0 else { return [] }
        let title: String
        let shortTitle: String
        switch point.bucket {
        case let .month(month):
            title = MoneyOperationPresentation.month(month, locale: locale)
            shortTitle = MoneyOperationPresentation.abbreviatedMonth(month, locale: locale)
        case let .day(day):
            title = MoneyOperationPresentation.date(day, locale: locale)
            shortTitle = MoneyOperationPresentation.abbreviatedDate(day, locale: locale)
        }
        return MoneyOperation.Kind.allCases.compactMap { kind in
            let amount = kind == .expense ? point.expenses : point.income
            guard amount > 0 else { return nil }
            return .init(subject: .bucket(point.bucket), kind: kind, title: title, shortTitle: shortTitle, amount: amount)
        }
    }

    private func selectSpendingBucket(_ bucket: MoneyChartPoint.Bucket) {
        mapMode = .dates
        selectedGroup = nil
        switch bucket {
        case let .month(month):
            selectSpendingMonth(month)
        case let .day(day):
            selectSpendingDay(day)
        }
    }

    private func returnFromSpendingDetail() {
        if showsDailySpending {
            endDateEditing()
            showsDailySpending = false
        } else {
            returnToMonths()
        }
    }

    private func periodHeading(compact: Bool) -> some View {
        Text(AppText.string("money.periodHeading"))
            .font(.custom("Georgia", size: compact ? 23 : 28))
            .accessibilityAddTraits(.isHeader)
    }

    private var periodPicker: some View {
        Picker(AppText.string("money.period"), selection: Binding(get: { period }, set: changePeriod)) {
            ForEach(MoneyPeriod.allCases) { option in
                Text(periodName(option)).tag(option)
            }
        }
        .labelsHidden()
        .accessibilityIdentifier("desktop.money.period")
    }

    private var segmentedPeriodPicker: some View {
        periodPicker
            .pickerStyle(.segmented)
            .tint(segmentedPickerTint)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func periodName(_ option: MoneyPeriod) -> String {
        switch option {
        case .today: AppText.string("money.period.today")
        case .sevenDays: AppText.string("money.period.sevenDays")
        case .thirtyDays: AppText.string("money.period.thirtyDays")
        case .threeMonths: AppText.string("money.period.threeMonths")
        case .sixMonths: AppText.string("money.period.sixMonths")
        case .twelveMonths: AppText.string("money.period.twelveMonths")
        case .all: AppText.string("money.period.all")
        }
    }

    private func periodRange(from first: Day) -> String {
        let end = MoneyOperationPresentation.date(today, locale: locale)
        if first == today { return end }
        let beginning = MoneyOperationPresentation.date(first, locale: locale, includeYear: first.year != today.year)
        return AppText.string("money.range", beginning, end)
    }

    @ViewBuilder private func periodTotals(_ totals: MoneyTotals, compact: Bool) -> some View {
        let accent = palette.accentInk(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
        if compact {
            HStack(alignment: .top, spacing: 8) {
                MoneyMetric(label: AppText.string("money.spent"), amount: totals.expenses, color: accent,
                            identifier: "desktop.money.spent", flexible: true)
                Divider().frame(height: 33)
                receivedMetric(totals.income, identifier: "desktop.money.received", flexible: true)
                Divider().frame(height: 33)
                MoneyMetric(label: AppText.string("money.balance"), amount: totals.balance, showsPositiveSign: true,
                            identifier: "desktop.money.balance", flexible: true)
            }
        } else {
            regularPeriodTotals(totals, accent: accent)
        }
    }

    private func regularPeriodTotals(_ totals: MoneyTotals, accent: Color) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 13) {
                MoneyMetric(label: AppText.string("money.spent"), amount: totals.expenses, color: accent, large: true,
                            identifier: "desktop.money.spent")
                Divider().frame(height: 39)
                receivedMetric(totals.income, identifier: "desktop.money.received", large: true)
                Divider().frame(height: 39)
                MoneyMetric(label: AppText.string("money.balance"), amount: totals.balance, large: true, showsPositiveSign: true,
                            identifier: "desktop.money.balance")
            }
            VStack(alignment: .leading, spacing: 6) {
                MoneyMetric(label: AppText.string("money.spent"), amount: totals.expenses, color: accent,
                            identifier: "desktop.money.spent")
                receivedMetric(totals.income, identifier: "desktop.money.received")
                MoneyMetric(label: AppText.string("money.balance"), amount: totals.balance, showsPositiveSign: true,
                            identifier: "desktop.money.balance")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func receivedMetric(_ amount: Int64, identifier: String, large: Bool = false, flexible: Bool = false) -> some View {
        let highContrast = accessibilitySettings.prefersHighContrast
        let ink = amount > 0 ? palette.incomeInk(for: colorScheme, highContrast: highContrast) : nil
        return MoneyMetric(label: AppText.string("money.received"), amount: amount, color: ink, large: large,
                           identifier: identifier, flexible: flexible)
    }

    private var inspector: some View {
        let day = currentDay
        let rows = store.operations.filter { $0.day == day }
        let totals = MoneyTotals(rows)
        let highContrast = accessibilitySettings.prefersHighContrast
        return VStack(alignment: .leading, spacing: 0) {
            datePicker
                .padding(.horizontal, 17)
                .frame(height: 54)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(day == today ? AppText.string("money.period.today") :
                            MoneyOperationPresentation.date(day, locale: locale, includeYear: false))
                        .font(.custom("Georgia", size: 26))
                        .accessibilityAddTraits(.isHeader)
                    Text(MoneyOperationPresentation.date(day, locale: locale))
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .accessibilityIdentifier("desktop.money.day.date")
                        .uiSmokeControl(id: "desktop.money.day.date", value: { MoneyOperationPresentation.date(day, locale: locale) })
                    if chartMode == .expenses && day < start {
                        Text(AppText.string("money.outsidePeriod"))
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk(for: colorScheme))
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        MoneyMetric(label: AppText.string("money.spent"), amount: totals.expenses,
                                    identifier: "desktop.money.day.spent")
                        receivedMetric(totals.income, identifier: "desktop.money.day.received")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        MoneyMetric(label: AppText.string("money.spent"), amount: totals.expenses,
                                    identifier: "desktop.money.day.spent")
                        receivedMetric(totals.income, identifier: "desktop.money.day.received")
                    }
                }
                Divider()
                HStack {
                    Text(AppText.string("money.transactions"))
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if rows.count > MoneyTodayBreakdown.itemizedOperationLimit {
                        Spacer()
                        let count = rows.count.formatted(.number.locale(locale))
                        Text(count)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk(for: colorScheme))
                            .accessibilityLabel(MoneyOperationPresentation.countLabel(rows.count, locale: locale))
                            .accessibilityIdentifier("desktop.money.day.operation-count")
                            .uiSmokeControl(id: "desktop.money.day.operation-count", value: { count })
                    }
                }
                MoneyOperationList(store: store, operations: rows, surface: .desktop,
                                   canMutate: canMutate, edit: edit, dismissals: dismissals)
                    .id(MoneyChartPoint.key(day))
            }
            .padding(17)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast))
    }

    private func groupInspector(_ group: MoneyNameGroup, from first: Day) -> some View {
        let rows = group.operations.sorted { $0.day > $1.day }
        let secondary = palette.secondaryInk(for: colorScheme)
        let count = MoneyOperationPresentation.countLabel(rows.count, locale: locale)
        return VStack(alignment: .leading, spacing: 12) {
            Button(action: { selectedGroup = nil }) {
                Label(AppText.string("money.spending.backToDay"), systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("desktop.money.group.back")
            .uiSmokeControl(id: "desktop.money.group.back", action: { selectedGroup = nil })
            VStack(alignment: .leading, spacing: 4) {
                Text(group.title)
                    .font(.custom("Georgia", size: 24))
                    .lineLimit(2)
                    .help(group.title)
                    .accessibilityAddTraits(.isHeader)
                    .uiSmokeControl(id: "desktop.money.group.title", value: { group.title })
                Text(periodRange(from: first))
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
            if group.kind == .income {
                receivedMetric(group.amount, identifier: "desktop.money.group.received")
            } else {
                MoneyMetric(label: AppText.string("money.spent"), amount: group.amount,
                            color: palette.accentInk(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast),
                            identifier: "desktop.money.group.spent")
            }
            Text(count + " · " + group.percentage(locale: locale))
                .foregroundStyle(secondary)
                .uiSmokeControl(id: "desktop.money.group.count", value: { String(rows.count) })
            Divider()
            MoneyOperationList(store: store, operations: rows, surface: .desktop,
                               canMutate: canMutate, edit: edit, dismissals: dismissals, context: .group)
                .id(group.id)
        }
        .padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: accessibilitySettings.prefersHighContrast))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money.group")
    }

    private var searchInspector: some View {
        let rows = search.matches(in: store.operations, kind: searchScope.kind).sorted { $0.day > $1.day }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(AppText.string("money.search.results"))
                    .font(.custom("Georgia", size: 26))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("money.search.entireJournal"))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
            }
            searchScopePicker
            Divider()
            MoneyOperationList(store: store, operations: rows, surface: .desktop,
                               canMutate: canMutate, edit: edit, context: .search)
        }
        .padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surface(for: colorScheme, elevated: false,
                                            highContrast: accessibilitySettings.prefersHighContrast))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money.search.results")
        .uiSmokeControl(id: "desktop.money.search.results")
    }

    private var searchScopePicker: some View {
        ViewThatFits(in: .horizontal) {
            searchScopeControl
                .pickerStyle(.segmented)
                .tint(segmentedPickerTint)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
            searchScopeControl.pickerStyle(.menu)
        }
        .uiSmokeControl(id: "desktop.money.search.scope.all", action: { searchScope = .all }, value: { searchScope.rawValue })
        .uiSmokeControl(id: "desktop.money.search.scope.expense", action: { searchScope = .expense })
        .uiSmokeControl(id: "desktop.money.search.scope.income", action: { searchScope = .income })
    }

    private var searchScopeControl: some View {
        Picker(AppText.string("money.kind"), selection: $searchScope) {
            ForEach(MoneySearchScope.allCases) { scope in
                Text(scope.title)
                    .accessibilityIdentifier("desktop.money.search.scope.\(scope.rawValue)")
                    .tag(scope)
            }
        }
        .labelsHidden()
        .accessibilityIdentifier("desktop.money.search.scope")
    }

    private func historyInspector(for month: MoneyMonth) -> MoneyHistoryInspector {
        let rows = MoneyHistoryDaySummary.rows(in: month, through: today, operations: store.operations)
        let title = AppText.string("money.history.byDay", MoneyOperationPresentation.monthName(month, locale: locale).capitalized(with: locale))
        return MoneyHistoryInspector(title: title, range: historyInspectorRange(month), month: month, rows: rows)
    }

    private func historyInspectorRange(_ month: MoneyMonth) -> String {
        guard month.contains(today), today < month.lastDay else {
            return MoneyOperationPresentation.month(month, locale: locale)
        }
        let end = MoneyOperationPresentation.date(today, locale: locale)
        if month.firstDay == today { return end }
        let start = MoneyOperationPresentation.date(month.firstDay, locale: locale, includeYear: false)
        return AppText.string("money.range", start, end)
    }

    private var datePicker: some View {
        let calendar = MoneyLedger.civilCalendar
        return HStack(spacing: 3) {
            Text(AppText.string("money.day"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
            Spacer(minLength: 3)
            moveDay(by: -1, label: AppText.string("money.previousDay"), id: "desktop.money.day.previous", symbol: "chevron.left")
            DatePicker(AppText.string("money.day"), selection: Binding(
                get: { currentDay.date(calendar: calendar) },
                set: { date in
                    let day = Day(date, calendar: calendar)
                    lastDatePickerEdit = day
                    selectDay(day)
                }
            ), in: MoneyLedger.firstSupportedDay.date(calendar: calendar)...today.date(calendar: calendar),
               displayedComponents: .date)
            .labelsHidden()
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
            .focused($datePickerFocused)
            .accessibilityIdentifier("desktop.money.day.picker")
            .id(datePickerIdentity)
            moveDay(by: 1, label: AppText.string("money.nextDay"), id: "desktop.money.day.next", symbol: "chevron.right")
        }
    }

    private func moveDay(by offset: Int, label: String, id: String, symbol: String) -> some View {
        let isAvailable = adjacentInspectorDay(by: offset) != nil
        let action: () -> Void = {
            guard let destination = adjacentInspectorDay(by: offset) else { return }
            endDateEditing()
            selectDay(destination)
        }
        return AuroraSymbolAction(symbolName: symbol, surface: .desktop, tone: .secondary,
                                  accessibilityLabel: label, action: action)
            .help(label)
            .accessibilityIdentifier(id)
            .uiSmokeControl(id: id, action: action)
            .disabled(!isAvailable)
            .opacity(isAvailable ? 1 : 0.45)
    }

    private func adjacentInspectorDay(by offset: Int) -> Day? {
        MoneyLedger.adjacentDay(currentDay, by: offset).flatMap { $0 <= today ? $0 : nil }
    }

    private func chartPoints(from first: Day, operations: [MoneyOperation]) -> [MoneyChartPoint] {
        if chartIsMonthly {
            return MoneyLedger.monthBuckets(operations, from: MoneyMonth(first), through: today).map {
                MoneyChartPoint(bucket: .month($0.month), expenses: $0.totals.expenses, income: $0.totals.income)
            }
        }
        let last = chartMonth.map { min($0.lastDay, today) } ?? today
        return MoneyLedger.dayBuckets(operations, from: chartMonth?.firstDay ?? first, through: last).map {
            MoneyChartPoint(bucket: .day($0.day), expenses: $0.totals.expenses, income: $0.totals.income)
        }
    }

    private func changePeriod(_ next: MoneyPeriod) {
        endDateEditing()
        selectedGroup = nil
        period = next
        chartMonth = nil
        showsDailySpending = false
        if currentDay < start { selectedDay = nil }
    }

    private func changeChartMode(_ mode: ChartMode) {
        guard chartMode != mode else { return }
        endDateEditing()
        if mode == .history { hasOpenedHistory = true }
        selectedGroup = nil
        chartMode = mode
        revealSelectedHistoryMonth(currentDay)
        synchronizeChartMonth(with: currentDay)
    }

    private func changeHistoryRange(_ range: MoneyHistoryRange) {
        guard historyRange != range else { return }
        endDateEditing()
        historyRange = range
        historyRevealMonth = nil
        if historyContains(currentDay, in: range) { revealSelectedHistoryMonth(currentDay) }
        else { selectDay(today) }
    }

    private func revealSelectedHistoryMonth(_ day: Day) {
        guard chartMode == .history else { return }
        if !historyContains(day, in: historyRange) { historyRange = .all }
        let month = MoneyMonth(day)
        if let historyRevealMonth, month >= historyRevealMonth { return }
        let firstSavedMonth = MoneyMonth(MoneyPeriod.all.firstDay(through: today, operations: store.operations))
        // A plotted month is already within the current domain. Only an incoming date
        // outside it (including after a journal edit) extends the browsing range.
        if month < firstSavedMonth { historyRevealMonth = month }
    }

    private func historyContains(_ day: Day, in range: MoneyHistoryRange) -> Bool {
        let month = MoneyMonth(day)
        return range.firstMonth(from: month, through: MoneyMonth(today)) == month
    }

    private func selectHistoryMonth(_ month: MoneyMonth) {
        guard month != MoneyMonth(currentDay) else { return }
        selectDay(day(in: month))
    }

    private func day(in month: MoneyMonth) -> Day {
        if month.contains(today) { return today }
        return store.operations.lazy.filter { month.contains($0.day) }.map(\.day).max() ?? month.lastDay
    }

    private func endDateEditing() {
        datePickerFocused = false
    }

    private func selectPoint(_ point: MoneyChartPoint) {
        selectSpendingBucket(point.bucket)
    }

    private func selectSpendingDay(_ day: Day) {
        endDateEditing()
        selectDay(day)
        showsDailySpending = true
    }

    private func returnToMonths() {
        endDateEditing()
        chartMonth = nil
        showsDailySpending = false
    }

    private func selectSpendingMonth(_ month: MoneyMonth) {
        endDateEditing()
        chartMonth = month
        showsDailySpending = false
        selectDay(day(in: month))
    }

    private func selectDay(_ day: Day) {
        guard day >= MoneyLedger.firstSupportedDay, day <= today else { return }
        selectedDay = day
        synchronizeChartMonth(with: day)
    }

    private func synchronizeChartMonth(with day: Day) {
        guard chartMode == .expenses, chartMonth != nil else { return }
        chartMonth = day < start ? nil : MoneyMonth(min(day, today))
    }
}

private struct MoneyChartViewport<Content: View>: View {
    let store: MoneyStore
    let compact: Bool
    let isActive: Bool
    let scope: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compact ? 9 : 18) {
                MoneyWriteError(store: store)
                content()
            }
            .padding(.horizontal, 23)
            .padding(.top, compact ? 3 : 5)
            .padding(.bottom, 23)
            .frame(maxWidth: .infinity, alignment: .leading)
            .uiSmokeControl(id: "desktop.money.overview.scroll.\(scope)")
        }
        .coordinateSpace(name: MoneySpendingTiles.scrollSpace)
        .accessibilityIdentifier("desktop.money.overview.scroll")
        .opacity(isActive ? 1 : 0)
        .disabled(!isActive)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
    }
}

private struct MoneyBalanceHeading: View {
    @Environment(\.countdownPalette) private var palette
    let amount: Decimal?
    let surface: AuroraSymbolAction.Surface
    let canEdit: Bool
    let isEditing: Bool
    @Binding var focusPending: Bool
    let edit: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var editFocused: Bool

    private var controlPrefix: String { surface == .mini ? "panel.money.balance" : "desktop.money.balance" }
    private var shouldRestoreFocus: Bool { focusPending && !isEditing && canEdit }

    var body: some View {
        MoneyBalanceLayout {
            Text(AppText.string("money.balance.current"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .accessibilityAddTraits(.isHeader)
            if let amount {
                let label = MoneyAmount.formatBalance(amount, locale: locale)
                ViewThatFits(in: .horizontal) {
                    value(label, compact: false)
                    value(label, compact: true)
                }
                .uiSmokeControl(id: "\(controlPrefix).current", value: { label })
            }
            balanceButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: shouldRestoreFocus) {
            guard shouldRestoreFocus else { return }
            // The editor releases its text responder before the balance action can take focus.
            await Task.yield()
            guard !Task.isCancelled else { return }
            editFocused = true
            focusPending = false
        }
    }

    private func value(_ label: String, compact: Bool) -> some View {
        let size: CGFloat = compact ? 24 : (surface == .mini ? 32 : 34)
        return Text(label)
            .font(.custom("Georgia", size: size))
            .tracking(-0.65)
            .lineLimit(1)
            .minimumScaleFactor(compact ? 0.7 : 1)
            .fixedSize(horizontal: !compact, vertical: true)
            .frame(maxWidth: compact ? .infinity : nil, alignment: .leading)
            .accessibilityLabel(label)
            .accessibilityIdentifier("\(controlPrefix).current")
    }

    private var balanceButton: some View {
        let isPrimary = amount == nil
        let label = isPrimary ? AppText.string("money.balance.set") : AppText.string("money.balance.adjust")
        return Button(action: edit) {
            if isPrimary {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
            } else {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 28, height: 28)
            }
        }
        .buttonStyle(MoneyBalanceActionStyle(isPrimary: isPrimary, isFocused: editFocused))
        .keyboardFocusableAction {
            if canEdit { edit() }
        }
        .focused($editFocused)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("\(controlPrefix).edit")
        .uiSmokeControl(id: "\(controlPrefix).edit", action: edit, value: { label })
        .uiSmokeControl(id: "\(controlPrefix).focus", value: { editFocused ? "focused" : "unfocused" })
        .disabled(!canEdit)
    }
}

private struct MoneyBalanceLayout: Layout {
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(for: subviews, width: proposal.width).reduce(CGRect.zero) { $0.union($1) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            let origin = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            subview.place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat?) -> [CGRect] {
        guard let label = subviews.first, let button = subviews.last, subviews.count >= 2 else { return [] }
        let labelSize = label.sizeThatFits(.unspecified)
        let buttonSize = button.sizeThatFits(.unspecified)
        let labelFrame = CGRect(origin: .zero, size: labelSize)
        guard subviews.count == 3 else {
            return [labelFrame, CGRect(origin: CGPoint(x: 0, y: labelSize.height), size: buttonSize)]
        }
        let amount = subviews[1]
        let ideal = amount.sizeThatFits(.unspecified)
        let regularWidth = ideal.width + spacing + buttonSize.width
        guard let width, width < regularWidth else {
            let rowHeight = max(ideal.height, buttonSize.height)
            return [
                labelFrame,
                CGRect(origin: CGPoint(x: 0, y: labelSize.height + (rowHeight - ideal.height) / 2), size: ideal),
                CGRect(origin: CGPoint(x: ideal.width + spacing, y: labelSize.height + (rowHeight - buttonSize.height) / 2),
                       size: buttonSize)
            ]
        }
        let headerHeight = max(labelSize.height, buttonSize.height)
        let compact = amount.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let buttonX = max(labelSize.width + spacing, width - buttonSize.width)
        return [
            CGRect(origin: CGPoint(x: 0, y: (headerHeight - labelSize.height) / 2), size: labelSize),
            CGRect(origin: CGPoint(x: 0, y: headerHeight), size: compact),
            CGRect(origin: CGPoint(x: buttonX, y: (headerHeight - buttonSize.height) / 2), size: buttonSize)
        ]
    }
}

private struct MoneyBalanceActionStyle: ButtonStyle {
    @Environment(\.countdownPalette) private var palette
    let isPrimary: Bool
    let isFocused: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    func makeBody(configuration: Configuration) -> some View {
        let highContrast = accessibilitySettings.prefersHighContrast
        let accent = palette.color("money.balance_button.background", for: colorScheme, highContrast: highContrast,
                                   fallback: palette.accent(for: colorScheme, highContrast: highContrast))
        let foreground = isPrimary ? palette.color(
            "money.balance_button.text", for: colorScheme, highContrast: highContrast,
            fallback: palette.onAccent(for: colorScheme, highContrast: highContrast)
        )
            : palette.secondaryInk(for: colorScheme)
        let background = if isPrimary {
            if configuration.isPressed {
                palette.color("money.balance_button.pressed_background", for: colorScheme, highContrast: highContrast,
                              fallback: colorScheme == .light ? palette.accentInk(for: colorScheme, highContrast: highContrast)
                                                              : accent.opacity(0.78))
            } else {
                accent
            }
        } else if configuration.isPressed {
            palette.accentSurface(for: colorScheme, highContrast: highContrast)
        } else {
            Color.clear
        }
        let shape = RoundedRectangle(cornerRadius: AuroraInstrument.controlCornerRadius)
        return configuration.label
            .foregroundStyle(foreground)
            .padding(.horizontal, isPrimary ? 12 : 0)
            .frame(minHeight: 28)
            .background(background, in: shape)
            .overlay {
                if isFocused && isEnabled {
                    let color = isPrimary ? foreground : palette.accentInk(for: colorScheme, highContrast: highContrast)
                    shape.strokeBorder(color, lineWidth: highContrast ? 2 : 1)
                        .padding(isPrimary ? 2 : 0)
                        .allowsHitTesting(false)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : palette.opacity("money.balance_button.disabled_opacity", for: colorScheme,
                                                    highContrast: highContrast, fallback: 0.55))
    }
}

private struct MoneyMetric: View {
    @Environment(\.countdownPalette) private var palette
    let label: String
    let amount: Int64
    var color: Color?
    var large = false
    var showsPositiveSign = false
    let identifier: String
    var flexible = false
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let text = (showsPositiveSign && amount > 0 ? "+" : "") + MoneyAmount.format(amount, locale: locale)
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
            Text(text)
                .font(large ? .custom("Georgia", size: 26) : .system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color ?? palette.ink(for: colorScheme))
                .lineLimit(flexible ? 1 : nil)
                .minimumScaleFactor(flexible ? 0.65 : 1)
                .fixedSize(horizontal: !flexible, vertical: true)
                .accessibilityIdentifier(identifier)
                .uiSmokeControl(id: identifier, value: { text })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MoneyHistoryDaySummary: Identifiable {
    let day: Day
    let totals: MoneyTotals

    var id: Day { day }

    static func rows(in month: MoneyMonth, through today: Day, operations: [MoneyOperation]) -> [Self] {
        MoneyLedger.dayBuckets(operations, from: month.firstDay, through: min(month.lastDay, today))
            .reversed().compactMap { day, totals in
                guard totals.expenses > 0 || totals.income > 0 else { return nil }
                return Self(day: day, totals: totals)
            }
    }
}

private struct MoneyHistoryInspector: View {
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    let title: String
    let range: String
    let month: MoneyMonth
    let rows: [MoneyHistoryDaySummary]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.custom("Georgia", size: 23))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("desktop.money.history.inspector.title")
                    .uiSmokeControl(id: "desktop.money.history.inspector.title", value: { title })
                Text(range)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
            }
            Divider()
            MoneyHistorySummaryView(rows: rows)
        }
        .padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surface(for: colorScheme, elevated: false,
                                    highContrast: accessibilitySettings.prefersHighContrast))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money.history.inspector")
        .uiSmokeControl(id: "desktop.money.history.inspector", value: { "\(month.year)-\(month.month)" })
    }
}

private struct MoneyHistorySummaryView: View {
    @Environment(\.countdownPalette) private var palette
    let rows: [MoneyHistoryDaySummary]

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private let dateColumnWidth: CGFloat = 47
    private let columnSpacing: CGFloat = 6
    private let amountScale: CGFloat = 0.75

    var body: some View {
        ScrollView {
            if rows.isEmpty {
                Text(AppText.string("money.history.emptyMonth"))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .accessibilityIdentifier("desktop.money.history.inspector.empty")
                    .uiSmokeControl(id: "desktop.money.history.inspector.empty")
            } else {
                let amountWidth = amountColumnWidth
                ViewThatFits(in: .horizontal) {
                    tabularSummary(amountWidth: amountWidth)
                        .frame(minWidth: dateColumnWidth + (amountWidth + columnSpacing) * 2 + 16)
                        .uiSmokeControl(id: "desktop.money.history.summary", value: { "columns" })
                    summaryRows(amountWidth: nil)
                        .uiSmokeControl(id: "desktop.money.history.summary", value: { "stacked" })
                }
            }
        }
    }

    private var amountColumnWidth: CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let widths = rows.flatMap { row in
            [row.totals.expenses, row.totals.income].map { amount in
                (MoneyAmount.format(amount, locale: locale) as NSString).size(withAttributes: [.font: font]).width
            }
        }
        return max(66, ceil((widths.max() ?? 0) * amountScale) + 2)
    }

    private func tabularSummary(amountWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: columnSpacing) {
                columnHeading("money.report.dateColumn")
                    .frame(minWidth: dateColumnWidth, idealWidth: dateColumnWidth, maxWidth: .infinity, alignment: .leading)
                columnHeading("money.spent").frame(width: amountWidth, alignment: .trailing)
                columnHeading("money.received").frame(width: amountWidth, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            Divider()
            summaryRows(amountWidth: amountWidth)
        }
    }

    private func summaryRows(amountWidth: CGFloat?) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                dayRow(row, amountWidth: amountWidth)
                Divider()
            }
        }
    }

    private func dayRow(_ row: MoneyHistoryDaySummary, amountWidth: CGFloat?) -> some View {
        let id = "desktop.money.history.day.\(MoneyChartPoint.key(row.day))"
        let date = MoneyOperationPresentation.date(row.day, locale: locale, includeYear: false)
        let highContrast = accessibilitySettings.prefersHighContrast
        let expense = palette.accentInk(for: colorScheme, highContrast: highContrast)
        let income = palette.incomeInk(for: colorScheme, highContrast: highContrast)
        let dateLabel = Text(date)
            .font(.system(size: 12, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("\(id).date")
            .uiSmokeControl(id: "\(id).date", value: { date })
        let spent = amount(row.totals.expenses, color: expense, label: "money.spent", id: "\(id).spent")
        let received = amount(row.totals.income, color: income, label: "money.received", id: "\(id).received")
        return Group {
            if let amountWidth {
                HStack(alignment: .firstTextBaseline, spacing: columnSpacing) {
                    dateLabel.frame(minWidth: dateColumnWidth, idealWidth: dateColumnWidth, maxWidth: .infinity, alignment: .leading)
                    spent.frame(width: amountWidth, alignment: .trailing)
                    received.frame(width: amountWidth, alignment: .trailing)
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    dateLabel
                    breakdown(label: "money.spent", amount: spent)
                    breakdown(label: "money.received", amount: received)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id)
    }

    private func breakdown<Amount: View>(label: String, amount: Amount) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            columnHeading(label).accessibilityHidden(true)
            amount.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func columnHeading(_ key: String) -> some View {
        Text(AppText.string(key))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(palette.secondaryInk(for: colorScheme))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func amount(_ amount: Int64, color: Color, label: String, id: String) -> some View {
        let value = MoneyAmount.format(amount, locale: locale)
        return Text(value)
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(amount == 0 ? palette.secondaryInk(for: colorScheme) : color)
            .lineLimit(1)
            .minimumScaleFactor(amountScale)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(AppText.string(label))
            .accessibilityValue(value)
            .accessibilityIdentifier(id)
            .uiSmokeControl(id: id, value: { value })
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct MoneyOperationList: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var store: MoneyStore
    let operations: [MoneyOperation]
    let surface: AuroraSymbolAction.Surface
    let canMutate: Bool
    let edit: (MoneyOperation) -> Void
    var focusAfterLastDelete: (() -> Void)?
    var dismissals: AnyPublisher<Void, Never>?
    enum Context { case day, search, group }
    var context = Context.day

    private struct PendingDeletion {
        let operation: MoneyOperation
        var revealed = false

        var phase: DeletionConfirmationPhase {
            revealed ? .ready(operation.id) : .revealing(operation.id)
        }
    }

    @State private var pendingDeletion: PendingDeletion?
    private var phase: DeletionConfirmationPhase { pendingDeletion?.phase ?? .closed }
    @State private var showsFocusEffect = false
    @FocusState private var confirmationFocus: DeletionConfirmationFocus?
    @FocusState private var focusedTrigger: UUID?
    @FocusState private var emptyFocused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private var controlPrefix: String {
        if context == .search { return "desktop.money.search" }
        if context == .group { return "desktop.money.group" }
        return surface == .mini ? "panel.money" : "desktop.money"
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                if operations.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(operations) { operation in
                            row(operation, reader: reader).id(operation.id)
                        }
                    }
                }
            }
            .onChange(of: operations) { updated in
                if let snapshot = pendingDeletion?.operation, !updated.contains(snapshot) { cancelDeletion() }
            }
        }
        .onExitCommand(perform: phase == .closed ? nil : cancelDeletion)
        .onReceive(dismissals ?? Empty<Void, Never>().eraseToAnyPublisher()) { _ in pendingDeletion = nil }
        .onChange(of: canMutate) { available in
            if !available { pendingDeletion = nil }
        }
    }

    private var emptyState: some View {
        let message: String
        if context == .search {
            message = AppText.string("money.search.empty")
        } else {
            message = surface == .mini ? AppText.string("money.emptyToday") : AppText.string("money.emptyDay")
        }
        let id = "\(controlPrefix).empty"
        return Text(message)
            .font(.caption)
            .foregroundStyle(palette.secondaryInk(for: colorScheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .focusable()
            .focused($emptyFocused)
            .accessibilityIdentifier(id)
            .uiSmokeControl(id: id)
    }

    private func row(_ operation: MoneyOperation, reader: ScrollViewProxy) -> some View {
        let title = MoneyOperationPresentation.title(operation)
        let amount = MoneyOperationPresentation.signedAmount(operation, locale: locale)
        let editID = "\(controlPrefix).edit.\(operation.id.uuidString)"
        let deleteID = "\(controlPrefix).delete.\(operation.id.uuidString)"
        let date = context != .day ? MoneyOperationPresentation.date(operation.day, locale: locale) : nil
        let description = rowDescription(operation, title: title, date: date)
        let amountLabel = rowAmount(amount, kind: operation.kind)
        let actions = rowActions(operation, title: title, amount: amount, date: date, editID: editID, deleteID: deleteID)
        return VStack(spacing: 0) {
            Group {
                if context != .day {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) {
                            description.frame(minWidth: 138, idealWidth: 138, maxWidth: .infinity, alignment: .leading)
                            amountLabel
                            actions
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            description
                            HStack(spacing: 5) {
                                Spacer(minLength: 0)
                                amountLabel
                                actions
                            }
                        }
                    }
                } else {
                    HStack(spacing: 5) {
                        description
                        amountLabel
                        actions
                    }
                }
            }
            .frame(minHeight: 43)
            .padding(.vertical, 3)
            if let snapshot = pendingDeletion?.operation, snapshot.id == operation.id {
                DeletionConfirmationDisclosure(phase: phase, onRevealed: { id in
                    if phase == .revealing(id) {
                        pendingDeletion?.revealed = true
                        reader.scrollTo(id)
                    }
                }) {
                    MoneyDeletionPrompt(operation: snapshot, controlPrefix: "\(controlPrefix).deletion",
                                        phase: phase, focus: $confirmationFocus, showsFocus: $showsFocusEffect,
                                        canConfirm: canMutate && store.canMutate,
                                        cancel: { _ in cancelDeletion() }, confirm: remove)
                        .padding(.bottom, 7)
                }
            }
            Divider()
        }
    }

    private func rowDescription(_ operation: MoneyOperation, title: String, date: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !operation.note.isEmpty {
                Text(MoneyOperationPresentation.kind(operation.kind))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
            }
            if let date {
                let dateID = "\(controlPrefix).date.\(operation.id.uuidString)"
                Text(date)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(dateID)
                    .uiSmokeControl(id: dateID, value: { date })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(title)
    }

    private func rowAmount(_ amount: String, kind: MoneyOperation.Kind) -> some View {
        let contrast = accessibilitySettings.prefersHighContrast
        let ink = kind == .income
            ? palette.color("money.operation_text.income", for: colorScheme, highContrast: contrast,
                            fallback: palette.incomeInk(for: colorScheme, highContrast: contrast))
            : palette.color("money.operation_text.expense", for: colorScheme, highContrast: contrast, fallback: .primary)
        return Text(amount)
            .font(.system(size: 13, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(ink)
            .fixedSize()
    }

    private func rowActions(_ operation: MoneyOperation, title: String, amount: String, date: String?,
                            editID: String, deleteID: String) -> some View {
        let editAction: () -> Void = {
            guard canMutate, store.canMutate else { return }
            pendingDeletion = nil
            edit(operation)
        }
        let editLabel = date.map { AppText.string("money.search.editNamed", title, amount, $0) }
            ?? AppText.string("money.editNamed", title, amount)
        return HStack(spacing: 1) {
            AuroraSymbolAction(symbolName: "pencil", surface: surface, tone: .secondary,
                               accessibilityLabel: editLabel, action: editAction)
                .help(AppText.string("money.edit"))
                .accessibilityIdentifier(editID)
                .uiSmokeControl(id: editID, action: editAction)
            if context != .search {
                let deleteLabel = date.map { AppText.string("money.spending.deleteNamed", title, amount, $0) }
                    ?? AppText.string("money.deleteNamed", title, amount)
                let deleteAction: () -> Void = {
                    guard canMutate, store.canMutate else { return }
                    showsFocusEffect = DeletionConfirmationFocus.keyboardEventIsCurrent
                    pendingDeletion = PendingDeletion(operation: operation)
                }
                AuroraSymbolAction(symbolName: "trash", surface: surface, tone: .secondary,
                                   accessibilityLabel: deleteLabel, action: deleteAction)
                    .help(AppText.string("money.delete"))
                    .focused($focusedTrigger, equals: operation.id)
                    .accessibilityIdentifier(deleteID)
                    .uiSmokeControl(id: deleteID, action: deleteAction)
            }
        }
        .disabled(!canMutate || !store.canMutate)
    }

    private func cancelDeletion() {
        guard !store.isSaving, let id = phase.requestID else { return }
        pendingDeletion = nil
        focusedTrigger = id
    }

    private func remove(_ id: UUID) {
        guard let snapshot = pendingDeletion?.operation, phase == .ready(id), canMutate, store.canMutate,
              let index = operations.firstIndex(of: snapshot), let write = store.remove(snapshot) else { return }
        let next = operations.indices.contains(index + 1) ? operations[index + 1] : operations[..<index].last
        Task { @MainActor in
            guard await write.value else { return }
            pendingDeletion = nil
            if let next {
                focusedTrigger = next.id
            } else if let focusAfterLastDelete {
                focusAfterLastDelete()
            } else {
                emptyFocused = true
            }
        }
    }
}

struct MoneyDeletionPrompt: View {
    let operation: MoneyOperation
    let controlPrefix: String
    let phase: DeletionConfirmationPhase
    let focus: FocusState<DeletionConfirmationFocus?>.Binding
    let showsFocus: Binding<Bool>
    let canConfirm: Bool
    let cancel: (UUID) -> Void
    let confirm: (UUID) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        let kind = MoneyOperationPresentation.kind(operation.kind)
        let amount = MoneyAmount.format(operation.amount, locale: locale)
        let date = MoneyOperationPresentation.date(operation.day, locale: locale)
        DeletionConfirmation(
            kind: .money, name: MoneyOperationPresentation.title(operation), controlPrefix: controlPrefix,
            requestID: phase.requestID, focus: focus, showsFocusEffect: showsFocus,
            warningOverride: AppText.string("money.deleteWarning", "\(kind) \(amount) · \(date)"),
            confirmDisabled: !canConfirm, cancel: cancel, confirm: confirm
        )
    }
}

private struct MoneyJournalStatus: View {
    @Environment(\.countdownPalette) private var palette
    @ObservedObject var store: MoneyStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 10) {
            if store.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityIdentifier("money.loading")
            } else if let error = store.error {
                Text(AppText.string("money.unavailableTitle"))
                    .font(.custom("Georgia", size: 22))
                    .accessibilityAddTraits(.isHeader)
                Text(error)
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(AppText.string("money.retry")) {
                    Task { await store.load() }
                }
                .auroraSecondaryAction()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MoneyWriteError: View {
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: MoneyStore

    var body: some View {
        if let error = store.error, !store.isUnavailable {
            HStack {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(palette.destructive(for: colorScheme, highContrast: palette.highContrast))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(AppText.string("common.ok"), action: store.clearError)
                    .buttonStyle(.borderless)
            }
        }
    }
}
