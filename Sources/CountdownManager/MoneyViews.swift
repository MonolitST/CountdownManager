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
    @ObservedObject var store: MoneyStore
    let today: Day
    let canMutate: Bool
    let add: () -> Void
    let edit: (MoneyOperation) -> Void
    var historicalOperationID: UUID?
    var openHistoricalDay: (Day) -> Void = { _ in }
    var dismissals: AnyPublisher<Void, Never>?

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @FocusState private var addFocused: Bool

    var body: some View {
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
                MoneyOperationList(store: store, content: .day(rows), surface: .mini,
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
        let accent = AuroraInstrument.accent(for: colorScheme, highContrast: highContrast)
        let label = AppText.string("money.add")
        let spent = MoneyAmount.format(totals.expenses, locale: locale)
        let received = MoneyAmount.format(totals.income, locale: locale)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(AppText.string("money.spentToday")).font(.system(size: 12, weight: .semibold))
                    Text(spent).font(.custom("Georgia", size: 32)).tracking(-1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .accessibilityIdentifier("panel.money.spent")
                        .uiSmokeControl(id: "panel.money.spent", value: { spent })
                }
                Spacer(minLength: 0)
                Button(action: add) {
                    Image(systemName: "plus")
                        .frame(width: 31, height: 31)
                        .foregroundStyle(colorScheme == .dark ? AuroraInstrument.canvas(for: colorScheme) : .white)
                        .background(accent, in: RoundedRectangle(cornerRadius: AuroraInstrument.controlCornerRadius))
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
            HStack {
                Text(AppText.string("money.received"))
                    .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
                Spacer()
                Text(received)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(totals.income > 0
                        ? MoneyOperationPresentation.incomeInk(for: colorScheme, highContrast: highContrast) : Color.primary)
                    .accessibilityIdentifier("panel.money.received")
                    .uiSmokeControl(id: "panel.money.received", value: { received })
            }
            .font(.system(size: 12))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AuroraInstrument.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(AuroraInstrument.stroke(for: colorScheme, highContrast: highContrast))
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
                    .foregroundStyle(AuroraInstrument.accentInk(
                        for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast
                    ))
                    .accessibilityIdentifier("panel.money.historical.open")
                    .uiSmokeControl(id: "panel.money.historical.open", action: { openHistoricalDay(operation.day) })
                    .disabled(!canMutate)
            }
            .font(.system(size: 11))
            .padding(8)
            .background(AuroraInstrument.accentSurface(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast),
                        in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

struct MoneyDesktopView<Guidance: View>: View {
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

    private struct HistoryDisclosure {
        var month: MoneyMonth?
        var expandedDays: Set<Day> = []

        mutating func move(to month: MoneyMonth) {
            guard self.month != month else { return }
            self = HistoryDisclosure(month: month)
        }
    }

    @ObservedObject var store: MoneyStore
    let today: Day
    let canMutate: Bool
    @Binding var selectedDay: Day?
    var historicalDayRequest: MoneyHandoff.DesktopRequest?
    let edit: (MoneyOperation) -> Void
    var dismissals: AnyPublisher<Void, Never>?
    let showsGuidance: Bool
    let canResize: Bool
    @ViewBuilder let guidance: () -> Guidance

    @State private var period = MoneyPeriod.sevenDays
    @State private var chartMonth: MoneyMonth?
    @State private var chartMode = ChartMode.expenses
    @State private var historyRange = MoneyHistoryRange.all
    @State private var historyShowsExpenses = true
    @State private var historyShowsIncome = true
    @State private var historyDisclosure = HistoryDisclosure()
    @State private var handledHistoricalDayRequest: UUID?
    @State private var datePickerIdentity = 0
    @State private var lastDatePickerEdit: Day?
    @FocusState private var datePickerFocused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private var currentDay: Day { min(selectedDay ?? today, today) }
    private var start: Day { period.firstDay(through: today) }
    private var chartIsMonthly: Bool { period == .twelveMonths && chartMonth == nil }
    private var journalNeedsAttention: Bool { store.isLoading || store.isUnavailable }
    private var segmentedPickerTint: Color {
        AuroraInstrument.accentInk(for: .light, highContrast: colorScheme == .light || accessibilitySettings.prefersHighContrast)
    }

    var body: some View {
        Group {
            if journalNeedsAttention && !showsGuidance {
                MoneyJournalStatus(store: store)
            } else {
                splitContent
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money")
        .uiSmokeControl(id: "desktop.money")
        .onChange(of: showsGuidance) { showing in
            if showing { endDateEditing() }
        }
        .onChange(of: selectedDay) { change in
            if let change { synchronizeChartMonth(with: change) }
        }
        .onChange(of: currentDay) { day in
            historyDisclosure.move(to: MoneyMonth(day))
            revealSelectedHistoryMonth(day)
            guard let lastEdit = lastDatePickerEdit, day != lastEdit else { return }
            // A native date segment can retain its last edit after an external date change.
            lastDatePickerEdit = nil
            datePickerIdentity &+= 1
        }
        .onChange(of: today) { day in
            if let selectedDay, selectedDay > day { self.selectedDay = nil }
            if let chartMonth, chartMonth.firstDay > day || chartMonth.firstDay < start { self.chartMonth = nil }
            revealSelectedHistoryMonth(currentDay)
        }
    }

    private var splitContent: some View {
        HSplitView {
            Group {
                if journalNeedsAttention { MoneyJournalStatus(store: store) }
                else { overview }
            }
            .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .background { DesktopDividerAnchor(target: .money) }
            .uiSmokeControl(id: "desktop.money.overview")
            ZStack {
                if !journalNeedsAttention {
                    Group {
                        if chartMode == .history {
                            historyInspector(for: MoneyMonth(currentDay))
                                .id(MoneyMonth(currentDay))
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
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                chartModePicker
                MoneyWriteError(store: store)
                if chartMode == .history {
                    let history = MoneyMonthlyHistory(operations: store.operations, today: today,
                                                      selectedDay: currentDay, range: historyRange)
                    MoneyMonthlyHistoryChart(points: history.points, selectedMonth: MoneyMonth(currentDay), today: today,
                                             range: historyRange, showsExpenses: $historyShowsExpenses, showsIncome: $historyShowsIncome,
                                             changeRange: changeHistoryRange, endDateEditing: endDateEditing,
                                             select: selectHistoryMonth)
                } else {
                    expenseOverview
                }
            }
            .padding(23)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
        .uiSmokeControl(id: "desktop.money.chart.expenses", action: { changeChartMode(.expenses) }, value: { chartMode.rawValue })
        .uiSmokeControl(id: "desktop.money.chart.history", action: { changeChartMode(.history) }, value: { chartMode.rawValue })
    }

    @ViewBuilder private var expenseOverview: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    periodHeading
                    Spacer(minLength: 12)
                    periodPicker.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    periodHeading
                    periodPicker
                }
            }
            Text(periodRange)
                .font(.system(size: 12))
                .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
        }
        let operations = store.operations.filter { start <= $0.day && $0.day <= today }
        periodTotals(MoneyTotals(operations))
        if period == .today {
            MoneyTodayChart(operations: operations) {
                endDateEditing()
                selectDay(today)
            }
        } else {
            MoneyExpenseChart(points: chartPoints, currentDay: currentDay, isMonthly: chartIsMonthly,
                              expandedMonth: chartMonth, select: selectPoint, back: returnToMonths)
        }
    }

    private var periodHeading: some View {
        Text(AppText.string("money.periodHeading"))
            .font(.custom("Georgia", size: 28))
            .accessibilityAddTraits(.isHeader)
    }

    private var periodPicker: some View {
        Picker(AppText.string("money.period"), selection: Binding(get: { period }, set: changePeriod)) {
            ForEach(MoneyPeriod.allCases) { option in
                Text(periodName(option)).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .tint(segmentedPickerTint)
        .accessibilityIdentifier("desktop.money.period")
        .uiSmokeControl(id: "desktop.money.period.today", action: { changePeriod(.today) }, value: { period.rawValue })
        .uiSmokeControl(id: "desktop.money.period.sevenDays", action: { changePeriod(.sevenDays) })
        .uiSmokeControl(id: "desktop.money.period.thirtyDays", action: { changePeriod(.thirtyDays) })
        .uiSmokeControl(id: "desktop.money.period.twelveMonths", action: { changePeriod(.twelveMonths) })
    }

    private func periodName(_ option: MoneyPeriod) -> String {
        switch option {
        case .today: AppText.string("money.period.today")
        case .sevenDays: AppText.string("money.period.sevenDays")
        case .thirtyDays: AppText.string("money.period.thirtyDays")
        case .twelveMonths: AppText.string("money.period.twelveMonths")
        }
    }

    private var periodRange: String {
        let end = MoneyOperationPresentation.date(today, locale: locale)
        if start == today { return end }
        let beginning = MoneyOperationPresentation.date(start, locale: locale, includeYear: start.year != today.year)
        return AppText.string("money.range", beginning, end)
    }

    private func periodTotals(_ totals: MoneyTotals) -> some View {
        let accent = AuroraInstrument.accentInk(for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast)
        return ViewThatFits(in: .horizontal) {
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

    private func receivedMetric(_ amount: Int64, identifier: String, large: Bool = false) -> some View {
        let highContrast = accessibilitySettings.prefersHighContrast
        let ink = amount > 0 ? MoneyOperationPresentation.incomeInk(for: colorScheme, highContrast: highContrast) : nil
        return MoneyMetric(label: AppText.string("money.received"), amount: amount, color: ink, large: large,
                           identifier: identifier)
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
                        .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
                        .accessibilityIdentifier("desktop.money.day.date")
                        .uiSmokeControl(id: "desktop.money.day.date", value: { MoneyOperationPresentation.date(day, locale: locale) })
                    if chartMode == .expenses && day < start {
                        Text(AppText.string("money.outsidePeriod"))
                            .font(.caption)
                            .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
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
                Text(AppText.string("money.transactions"))
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                MoneyOperationList(store: store, content: .day(rows), surface: .desktop,
                                   canMutate: canMutate, edit: edit, dismissals: dismissals)
                    .id(MoneyChartPoint.key(day))
            }
            .padding(17)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .background(AuroraInstrument.surface(for: colorScheme, elevated: false, highContrast: highContrast))
    }

    private func historyInspector(for month: MoneyMonth) -> some View {
        let groups = MoneyHistoryDayGroup.groups(in: month, through: today, operations: store.operations)
        let title = AppText.string("money.history.operationsInMonth", MoneyOperationPresentation.monthName(month, locale: locale))
        let request = pendingHistoryRequest(for: month)
        let expanded = Binding(
            get: {
                var days = historyDisclosure.month == month ? historyDisclosure.expandedDays : []
                if let day = pendingHistoryRequest(for: month)?.day { days.insert(day) }
                return days
            },
            set: { days in
                guard month == MoneyMonth(currentDay) else { return }
                historyDisclosure.move(to: month)
                historyDisclosure.expandedDays = days
                if let request = pendingHistoryRequest(for: month) { handledHistoricalDayRequest = request.id }
            }
        )
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.custom("Georgia", size: 23))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("desktop.money.history.inspector.title")
                    .uiSmokeControl(id: "desktop.money.history.inspector.title", value: { title })
                Text(historyInspectorRange(month))
                    .font(.caption)
                    .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
            }
            Divider()
            MoneyOperationList(store: store, content: .month(groups, expanded: expanded), surface: .desktop,
                               canMutate: canMutate, edit: edit, dismissals: dismissals, scrollRequest: request) { id in
                guard let pending = pendingHistoryRequest(for: month), pending.id == id,
                      let day = pending.day else { return }
                historyDisclosure.move(to: month)
                historyDisclosure.expandedDays.insert(day)
                handledHistoricalDayRequest = id
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AuroraInstrument.surface(for: colorScheme, elevated: false,
                                             highContrast: accessibilitySettings.prefersHighContrast))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money.history.inspector")
        .uiSmokeControl(id: "desktop.money.history.inspector", value: { "\(month.year)-\(month.month)" })
    }

    private func pendingHistoryRequest(for month: MoneyMonth) -> MoneyHandoff.DesktopRequest? {
        guard chartMode == .history, month == MoneyMonth(currentDay),
              let request = historicalDayRequest, request.id != handledHistoricalDayRequest,
              let day = request.day, day <= today, MoneyMonth(day) == month else { return nil }
        return request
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
                .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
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

    private var chartPoints: [MoneyChartPoint] {
        if chartIsMonthly {
            return MoneyLedger.monthBuckets(store.operations, from: MoneyMonth(start), through: today).map {
                MoneyChartPoint(day: $0.month.firstDay, expenses: $0.totals.expenses, income: $0.totals.income)
            }
        }
        let last = chartMonth.map { min($0.lastDay, today) } ?? today
        return MoneyLedger.dayBuckets(store.operations, from: chartMonth?.firstDay ?? start, through: last).map {
            MoneyChartPoint(day: $0.day, expenses: $0.totals.expenses, income: $0.totals.income)
        }
    }

    private func changePeriod(_ next: MoneyPeriod) {
        endDateEditing()
        period = next
        chartMonth = nil
        if currentDay < start { selectedDay = nil }
    }

    private func changeChartMode(_ mode: ChartMode) {
        guard chartMode != mode else { return }
        endDateEditing()
        handledHistoricalDayRequest = historicalDayRequest?.id
        chartMode = mode
        revealSelectedHistoryMonth(currentDay)
        synchronizeChartMonth(with: currentDay)
    }

    private func changeHistoryRange(_ range: MoneyHistoryRange) {
        guard historyRange != range else { return }
        endDateEditing()
        historyRange = range
        if !historyContains(currentDay, in: range) { selectDay(today) }
    }

    private func revealSelectedHistoryMonth(_ day: Day) {
        guard chartMode == .history, !historyContains(day, in: historyRange) else { return }
        historyRange = .all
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
        endDateEditing()
        if chartIsMonthly {
            let month = MoneyMonth(point.day)
            chartMonth = month
            selectDay(day(in: month))
        } else {
            selectDay(point.day)
        }
    }

    private func returnToMonths() {
        endDateEditing()
        chartMonth = nil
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

private struct MoneyMetric: View {
    let label: String
    let amount: Int64
    var color: Color?
    var large = false
    var showsPositiveSign = false
    let identifier: String
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let text = (showsPositiveSign && amount > 0 ? "+" : "") + MoneyAmount.format(amount, locale: locale)
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
            Text(text)
                .font(large ? .custom("Georgia", size: 26) : .system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color ?? AuroraInstrument.ink(for: colorScheme))
                .fixedSize()
                .accessibilityIdentifier(identifier)
                .uiSmokeControl(id: identifier, value: { text })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MoneyHistoryDayGroup: Identifiable {
    let day: Day
    let operations: [MoneyOperation]

    var id: Day { day }

    static func groups(in month: MoneyMonth, through today: Day, operations: [MoneyOperation]) -> [Self] {
        let rows = operations.filter { month.contains($0.day) && $0.day <= today }
        let grouped = Dictionary(grouping: rows, by: \.day)
        return grouped.map { Self(day: $0.key, operations: $0.value) }.sorted { $0.day > $1.day }
    }
}

private struct MoneyOperationList: View {
    private enum HistoryRow: Identifiable {
        enum ID: Hashable {
            case day(Day), operation(UUID)
        }

        case day(MoneyHistoryDayGroup), operation(MoneyOperation)

        var id: ID {
            switch self {
            case let .day(group): .day(group.day)
            case let .operation(operation): .operation(operation.id)
            }
        }
    }

    enum Content {
        case day([MoneyOperation])
        case month([MoneyHistoryDayGroup], expanded: Binding<Set<Day>>)

        var operations: [MoneyOperation] {
            switch self {
            case let .day(operations): operations
            case let .month(groups, _): groups.flatMap(\.operations)
            }
        }
    }

    @ObservedObject var store: MoneyStore
    let content: Content
    let surface: AuroraSymbolAction.Surface
    let canMutate: Bool
    let edit: (MoneyOperation) -> Void
    var focusAfterLastDelete: (() -> Void)?
    var dismissals: AnyPublisher<Void, Never>?
    var scrollRequest: MoneyHandoff.DesktopRequest?
    var didHandleScrollRequest: ((UUID) -> Void)?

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
    @FocusState private var focusedDay: Day?
    @FocusState private var emptyFocused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private var controlPrefix: String { surface == .mini ? "panel.money" : "desktop.money" }

    var body: some View {
        let operations = content.operations
        ScrollViewReader { reader in
            ScrollView {
                if operations.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 0) {
                        displayedOperations(reader: reader)
                    }
                }
            }
            .onChange(of: operations) { updated in
                if let snapshot = pendingDeletion?.operation, !updated.contains(snapshot) { cancelDeletion() }
                if case let .month(_, expanded) = content {
                    let remainingDays = expanded.wrappedValue.intersection(updated.map(\.day))
                    if remainingDays != expanded.wrappedValue { expanded.wrappedValue = remainingDays }
                }
            }
            .task(id: scrollRequest?.id) {
                guard let request = scrollRequest, let day = request.day else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                reader.scrollTo(HistoryRow.ID.day(day), anchor: .top)
                didHandleScrollRequest?(request.id)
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
        let id: String
        switch content {
        case .day:
            message = surface == .mini ? AppText.string("money.emptyToday") : AppText.string("money.emptyDay")
            id = "\(controlPrefix).empty"
        case .month:
            message = AppText.string("money.history.emptyMonth")
            id = "desktop.money.history.inspector.empty"
        }
        return Text(message)
            .font(.caption)
            .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .focusable()
            .focused($emptyFocused)
            .accessibilityIdentifier(id)
            .uiSmokeControl(id: id)
    }

    @ViewBuilder private func displayedOperations(reader: ScrollViewProxy) -> some View {
        switch content {
        case .day(let operations):
            ForEach(operations) { operation in
                row(operation, reader: reader).id(operation.id)
            }
        case let .month(groups, expanded):
            let rows: [HistoryRow] = groups.flatMap { group in
                [.day(group)] + (expanded.wrappedValue.contains(group.day) ? group.operations.map(HistoryRow.operation) : [])
            }
            ForEach(rows) { item in
                switch item {
                case let .day(group):
                    VStack(spacing: 0) {
                        dayGroupHeader(group, expanded: expanded)
                        if !expanded.wrappedValue.contains(group.day) { Divider() }
                    }
                    .id(item.id)
                case let .operation(operation):
                    row(operation, reader: reader).id(operation.id)
                }
            }
        }
    }

    private func dayGroupHeader(_ group: MoneyHistoryDayGroup, expanded: Binding<Set<Day>>) -> some View {
        let id = "desktop.money.history.day.\(MoneyChartPoint.key(group.day))"
        let date = MoneyOperationPresentation.date(group.day, locale: locale, includeYear: false)
        let count = MoneyOperationPresentation.countLabel(group.operations.count, locale: locale)
        let isExpanded = expanded.wrappedValue.contains(group.day)
        let toggle: () -> Void = {
            if expanded.wrappedValue.contains(group.day) {
                if pendingDeletion?.operation.day == group.day { pendingDeletion = nil }
                expanded.wrappedValue.remove(group.day)
            } else {
                expanded.wrappedValue.insert(group.day)
            }
        }
        return Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 11)
                    .accessibilityHidden(true)
                Text(date)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(count)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(.interaction, Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardFocusableAction(focused: focusedDay == group.day, activate: toggle)
        .focused($focusedDay, equals: group.day)
        .accessibilityLabel("\(date), \(count)")
        .accessibilityValue(AppText.string(isExpanded ? "icon.expanded" : "icon.collapsed"))
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: toggle, value: { isExpanded ? "expanded" : "collapsed" })
        .uiSmokeControl(id: "desktop.money.history.focus-day.\(MoneyChartPoint.key(group.day))",
                        action: { focusedDay = group.day },
                        value: { focusedDay == group.day ? "focused" : "" })
    }

    private func row(_ operation: MoneyOperation, reader: ScrollViewProxy) -> some View {
        let title = MoneyOperationPresentation.title(operation)
        let amount = MoneyOperationPresentation.signedAmount(operation, locale: locale)
        let highContrast = accessibilitySettings.prefersHighContrast
        let ink = operation.kind == .income
            ? MoneyOperationPresentation.incomeInk(for: colorScheme, highContrast: highContrast) : .primary
        let editID = "\(controlPrefix).edit.\(operation.id.uuidString)"
        let deleteID = "\(controlPrefix).delete.\(operation.id.uuidString)"
        return VStack(spacing: 0) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if !operation.note.isEmpty {
                        Text(MoneyOperationPresentation.kind(operation.kind))
                            .font(.system(size: 11))
                            .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(title)
                Text(amount)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(ink)
                    .fixedSize()
                rowActions(operation, title: title, amount: amount, editID: editID, deleteID: deleteID)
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

    private func rowActions(_ operation: MoneyOperation, title: String, amount: String,
                            editID: String, deleteID: String) -> some View {
        let editAction: () -> Void = {
            guard canMutate, store.canMutate else { return }
            pendingDeletion = nil
            edit(operation)
        }
        let deleteAction: () -> Void = {
            guard canMutate, store.canMutate else { return }
            showsFocusEffect = DeletionConfirmationFocus.keyboardEventIsCurrent
            pendingDeletion = PendingDeletion(operation: operation)
        }
        return HStack(spacing: 1) {
            AuroraSymbolAction(symbolName: "pencil", surface: surface, tone: .secondary,
                               accessibilityLabel: AppText.string("money.editNamed", title, amount), action: editAction)
                .help(AppText.string("money.edit"))
                .accessibilityIdentifier(editID)
                .uiSmokeControl(id: editID, action: editAction)
            AuroraSymbolAction(symbolName: "trash", surface: surface, tone: .secondary,
                               accessibilityLabel: AppText.string("money.deleteNamed", title, amount), action: deleteAction)
                .help(AppText.string("money.delete"))
                .focusable()
                .focused($focusedTrigger, equals: operation.id)
                .accessibilityIdentifier(deleteID)
                .uiSmokeControl(id: deleteID, action: deleteAction)
        }
        .disabled(!canMutate || !store.canMutate)
    }

    private func cancelDeletion() {
        guard !store.isSaving, let id = phase.requestID else { return }
        pendingDeletion = nil
        focusedTrigger = id
    }

    private func remove(_ id: UUID) {
        let operations = content.operations
        guard let snapshot = pendingDeletion?.operation, phase == .ready(id), canMutate, store.canMutate,
              let index = operations.firstIndex(of: snapshot), let write = store.remove(snapshot) else { return }
        let next = operations.indices.contains(index + 1) ? operations[index + 1] : operations[..<index].last
        Task { @MainActor in
            guard await write.value else { return }
            pendingDeletion = nil
            if let next {
                if case let .month(_, expanded) = content, !expanded.wrappedValue.contains(next.day) {
                    focusedDay = next.day
                } else {
                    focusedTrigger = next.id
                }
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
                    .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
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
    @ObservedObject var store: MoneyStore

    var body: some View {
        if let error = store.error, !store.isUnavailable {
            HStack {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(AppText.string("common.ok"), action: store.clearError)
                    .buttonStyle(.borderless)
            }
        }
    }
}
