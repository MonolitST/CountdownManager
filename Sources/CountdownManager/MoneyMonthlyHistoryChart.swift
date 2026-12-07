import AppKit
import CountdownCore
import SwiftUI

struct MoneyMonthlyHistoryChart: View {
    @Environment(\.countdownPalette) private var palette
    let points: [MoneyMonthlyHistory.Point]
    let selectedMonth: MoneyMonth
    let today: Day
    let range: MoneyHistoryRange
    @Binding var showsExpenses: Bool
    @Binding var showsIncome: Bool
    let changeRange: (MoneyHistoryRange) -> Void
    let endDateEditing: () -> Void
    let select: (MoneyMonth) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private let plotHeight: CGFloat = 176
    private let labelHeight: CGFloat = 20
    private let markerInset: CGFloat = 6

    private var gridHeight: CGFloat { plotHeight - markerInset * 2 }
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var expenseInk: Color {
        palette.color("money.history_chart.expense", for: colorScheme, highContrast: highContrast,
                      fallback: palette.accentInk(for: colorScheme, highContrast: highContrast))
    }
    private var incomeInk: Color {
        palette.color("money.history_chart.income", for: colorScheme, highContrast: highContrast,
                      fallback: palette.incomeInk(for: colorScheme, highContrast: highContrast))
    }
    private var secondary: Color { palette.secondaryInk(for: colorScheme) }
    private var stroke: Color { palette.stroke(for: colorScheme, highContrast: highContrast) }
    private var surface: Color { palette.surface(for: colorScheme, elevated: false, highContrast: highContrast) }
    private var controlSurface: Color { palette.timerSurface(for: colorScheme) }
    private var showsLines: Bool { showsExpenses || showsIncome }
    private var selectedIndex: Int? { points.firstIndex { $0.month == selectedMonth } }

    var body: some View {
        let selected = selectedIndex.map { points[$0] }
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack(spacing: 5) {
                seriesButton("expenses", color: expenseInk, isOn: $showsExpenses)
                seriesButton("income", color: incomeInk, isOn: $showsIncome)
            }
            if let selected {
                selectedReadout(selected)
            }
            timeline(selected)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(surface, in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(stroke)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money.history.chart")
        .uiSmokeControl(id: "desktop.money.history.chart", value: { range.rawValue })
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(AppText.string("money.history.chartTitle"))
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("money.history.subtitle"))
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 1) {
                ForEach(MoneyHistoryRange.allCases) { option in
                    rangeButton(option)
                }
            }
            .padding(1)
            .background(controlSurface, in: RoundedRectangle(cornerRadius: 6))
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(AppText.string("money.history.range"))
        }
    }

    private func rangeButton(_ option: MoneyHistoryRange) -> some View {
        let key = option.rawValue
        let id = "desktop.money.history.range.\(key)"
        let isSelected = option == range
        let title = switch option {
        case .threeMonths: AppText.string("money.history.threeMonths")
        case .sixMonths: AppText.string("money.history.sixMonths")
        case .all: AppText.string("money.history.all")
        }
        return Button {
            changeRange(option)
        } label: {
            Text(title)
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(isSelected ? palette.color("money.history_chart.range_selected_text", for: colorScheme,
                                                            highContrast: highContrast, fallback: .white)
                                            : palette.nativePrimary(for: colorScheme))
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(palette.color("money.history_chart.range_selected_background", for: colorScheme,
                                                highContrast: highContrast,
                                                fallback: palette.accentInk(for: .light, highContrast: highContrast)))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: { changeRange(option) })
    }

    private func seriesButton(_ key: String, color: Color, isOn: Binding<Bool>) -> some View {
        let id = "desktop.money.history.\(key)"
        let toggle = { isOn.wrappedValue.toggle() }
        return Button(action: toggle) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color.opacity(isOn.wrappedValue ? 1 : 0.35))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(seriesTitle(key))
                    .font(.caption)
                    .foregroundStyle(isOn.wrappedValue ? .primary : secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isOn.wrappedValue ? controlSurface : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(stroke) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: toggle, value: { isOn.wrappedValue ? "on" : "off" })
    }

    private func selectedReadout(_ point: MoneyMonthlyHistory.Point) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(periodLabel(point.month))
                .font(.caption)
                .foregroundStyle(secondary)
                .accessibilityIdentifier("desktop.money.history.selected-month")
                .uiSmokeControl(id: "desktop.money.history.selected-month", value: { monthKey(point.month) })
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    selectedAmounts(point.totals)
                }
                VStack(alignment: .leading, spacing: 5) {
                    selectedAmounts(point.totals)
                }
            }
        }
        .frame(minHeight: 55, alignment: .topLeading)
    }

    @ViewBuilder
    private func selectedAmounts(_ totals: MoneyTotals) -> some View {
        if showsExpenses {
            amountReadout("expenses", amount: totals.expenses, color: expenseInk)
        }
        if showsIncome {
            amountReadout("income", amount: totals.income, color: incomeInk)
        }
    }

    private func amountReadout(_ key: String, amount: Int64, color: Color) -> some View {
        let formatted = MoneyAmount.format(amount, locale: locale)
        let id = "desktop.money.history.selected.\(key)"
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(seriesTitle(key))
                .font(.caption)
                .foregroundStyle(secondary)
            Text(formatted)
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .accessibilityIdentifier(id)
                .uiSmokeControl(id: id, value: { formatted })
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func periodLabel(_ month: MoneyMonth) -> String {
        guard month.contains(today), today < month.lastDay else {
            return MoneyOperationPresentation.month(month, locale: locale)
        }
        let end = MoneyOperationPresentation.date(today, locale: locale)
        guard month.firstDay != today else { return end }
        let start = MoneyOperationPresentation.date(month.firstDay, locale: locale, includeYear: false)
        return AppText.string("money.range", start, end)
    }

    private func seriesTitle(_ key: String) -> String {
        key == "expenses" ? AppText.string("money.history.expenses") : AppText.string("money.history.income")
    }

    private func timeline(_ selected: MoneyMonthlyHistory.Point?) -> some View {
        let maximum = points.lazy.map { max($0.totals.expenses, $0.totals.income) }.max() ?? 0
        let scale = MoneyChartScale(maximum: maximum, intervals: 4)
        return HStack(alignment: .top, spacing: 8) {
            axis(scale)
                .opacity(showsLines ? 1 : 0)
            VStack(spacing: 0) {
                plot(scale, selected: selected)
                monthAxis
            }
        }
    }

    private func axis(_ scale: MoneyChartScale) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(scale.ticks, id: \.self) { tick in
                let label = tick == 0 ? MoneyAmount.format(0, locale: locale) :
                    (tick / 100).formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale))
                Text(label).monospacedDigit().fixedSize()
                if tick != 0 { Spacer(minLength: 0) }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(secondary)
        .frame(minWidth: 45, alignment: .trailing)
        .frame(height: gridHeight + 13)
        .offset(y: markerInset - 6.5)
        .accessibilityHidden(true)
    }

    private func plot(_ scale: MoneyChartScale, selected: MoneyMonthlyHistory.Point?) -> some View {
        Canvas { context, size in
            guard showsLines, !points.isEmpty else { return }
            drawChart(in: context, width: size.width, scale: scale)
        }
        .accessibilityHidden(true)
        .frame(height: plotHeight)
        .overlay {
            if showsLines, !points.isEmpty {
                GeometryReader { proxy in
                    MoneyChartPointerInput(choose: { x in
                        let width = columnWidth(for: proxy.size.width)
                        guard width > 0 else { return }
                        let column = (x - markerInset) / width
                        let index = max(0, min(points.count - 1, Int(column)))
                        select(points[index].month)
                    }, step: moveSelection)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppText.string("money.history.chartTitle"))
                .accessibilityValue(selected.map(selectionSummary) ?? "")
                .accessibilityAdjustableAction { direction in
                    let offset: Int
                    switch direction {
                    case .increment: offset = 1
                    case .decrement: offset = -1
                    @unknown default: return
                    }
                    endDateEditing()
                    moveSelection(by: offset)
                }
                .accessibilityIdentifier("desktop.money.history.plot")
            } else if !showsLines {
                Text(AppText.string("money.history.emptySeries"))
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
        }
        .uiSmokeControl(id: "desktop.money.history.plot")
    }

    private func selectionSummary(_ point: MoneyMonthlyHistory.Point) -> String {
        let period = periodLabel(point.month)
        let spent = MoneyAmount.format(point.totals.expenses, locale: locale)
        let received = MoneyAmount.format(point.totals.income, locale: locale)
        if showsExpenses && showsIncome {
            return "\(period), \(AppText.string("money.chart.amounts", spent, received))"
        }
        let amount = showsExpenses ? spent : received
        let label = AppText.string(showsExpenses ? "money.spent" : "money.received")
        return "\(period), \(label) \(amount)"
    }

    private func moveSelection(by offset: Int) {
        guard let selectedIndex else { return }
        let next = max(0, min(points.count - 1, selectedIndex + offset))
        guard next != selectedIndex else { return }
        select(points[next].month)
    }

    private func drawChart(in context: GraphicsContext, width: CGFloat, scale: MoneyChartScale) {
        let columnWidth = columnWidth(for: width)
        let index = selectedIndex
        var grid = Path()
        for tick in scale.ticks.indices {
            let y = markerInset + gridHeight * CGFloat(tick) / CGFloat(scale.ticks.count - 1)
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: width, y: y))
        }
        let gridColor = palette.color("money.history_chart.grid", for: colorScheme, highContrast: highContrast,
                                      fallback: stroke)
        context.stroke(grid, with: .color(gridColor))
        if let index {
            let x = columnCenter(index, columnWidth: columnWidth)
            let guide = Path { path in
                path.move(to: CGPoint(x: x, y: markerInset))
                path.addLine(to: CGPoint(x: x, y: plotHeight - markerInset))
            }
            let opacity = palette.opacity("money.history_chart.guide_opacity", for: colorScheme,
                                          highContrast: highContrast, fallback: highContrast ? 0.85 : 0.65)
            context.stroke(guide, with: .color(expenseInk.opacity(opacity)),
                           style: StrokeStyle(dash: [3, 4]))
        }
        if showsExpenses {
            drawSeries(in: context, amount: \.expenses, color: expenseInk, columnWidth: columnWidth, scale: scale)
        }
        if showsIncome {
            drawSeries(in: context, amount: \.income, color: incomeInk, columnWidth: columnWidth, scale: scale)
        }
        if let index {
            drawSelectedMarkers(in: context, index: index, columnWidth: columnWidth, scale: scale)
        }
    }

    private func drawSeries(
        in context: GraphicsContext,
        amount: KeyPath<MoneyTotals, Int64>,
        color: Color,
        columnWidth: CGFloat,
        scale: MoneyChartScale
    ) {
        let positions = points.enumerated().map { index, point in
            CGPoint(x: columnCenter(index, columnWidth: columnWidth),
                    y: markerHeight(for: point.totals[keyPath: amount], scale: scale))
        }
        var line = Path()
        line.addLines(positions)
        context.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: highContrast ? 2.5 : 2, lineCap: .round, lineJoin: .round))
        let radius = min(4, max(0.5, columnWidth * 0.33))
        var markers = Path()
        for position in positions {
            markers.addEllipse(in: markerBounds(at: position, radius: radius))
        }
        context.fill(markers, with: .color(color))
    }

    private func drawSelectedMarkers(
        in context: GraphicsContext,
        index: Int,
        columnWidth: CGFloat,
        scale: MoneyChartScale
    ) {
        let radius: CGFloat = 5.5
        let totals = points[index].totals
        let x = columnCenter(index, columnWidth: columnWidth)
        if showsExpenses {
            let position = CGPoint(x: x, y: markerHeight(for: totals.expenses, scale: scale))
            context.fill(Path(ellipseIn: markerBounds(at: position, radius: radius)), with: .color(expenseInk))
        }
        if showsIncome {
            let position = CGPoint(x: x, y: markerHeight(for: totals.income, scale: scale))
            // Both colors stay visible when the selected expense and income totals coincide.
            let incomeRadius = showsExpenses && totals.expenses == totals.income ? 3.0 : radius
            context.fill(Path(ellipseIn: markerBounds(at: position, radius: incomeRadius)), with: .color(incomeInk))
        }
    }

    private func markerHeight(for amount: Int64, scale: MoneyChartScale) -> CGFloat {
        markerInset + gridHeight * CGFloat(1 - scale.fraction(for: amount))
    }

    private func markerBounds(at position: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: position.x - radius, y: position.y - radius, width: radius * 2, height: radius * 2)
    }

    private var monthAxis: some View {
        GeometryReader { proxy in
            if let first = points.first?.month, let last = points.last?.month {
                let columnWidth = columnWidth(for: proxy.size.width)
                let includesYear = first.year != last.year
                let labelWidth: CGFloat = includesYear ? 49 : 34
                ForEach(labelIndices(width: proxy.size.width, columnWidth: columnWidth, labelWidth: labelWidth), id: \.self) { index in
                    let month = points[index].month
                    let isSelected = month == selectedMonth
                    let x = labelCenter(index, width: proxy.size.width, columnWidth: columnWidth, labelWidth: labelWidth)
                    Text(axisLabel(month, includesYear: includesYear))
                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected && showsLines ? expenseInk : secondary)
                        .fixedSize()
                        .accessibilityLabel(MoneyOperationPresentation.month(month, locale: locale))
                        .accessibilityHidden(index != 0)
                        .accessibilityIdentifier(index == 0 ? "desktop.money.history.first-month" : "")
                        .position(x: x, y: labelHeight / 2)
                }
            }
        }
        .frame(height: labelHeight)
        .uiSmokeControl(id: "desktop.money.history.first-month", value: { points.first.map { monthKey($0.month) } })
    }

    private func labelIndices(width: CGFloat, columnWidth: CGFloat, labelWidth: CGFloat) -> [Int] {
        let last = points.count - 1
        let minimumGap = labelWidth + 4
        guard last > 0, width >= labelWidth + minimumGap, columnWidth > 0 else { return [0] }
        let step = max(1, Int(ceil(minimumGap / columnWidth)))
        var indices = [0, last]
        if let selectedIndex, selectedIndex != 0, selectedIndex != last,
           labelsFit(at: selectedIndex, beside: indices, width: width, columnWidth: columnWidth, labelWidth: labelWidth) {
            indices.append(selectedIndex)
        }
        for index in stride(from: step, to: last, by: step) {
            if labelsFit(at: index, beside: indices, width: width, columnWidth: columnWidth, labelWidth: labelWidth) {
                indices.append(index)
            }
        }
        return indices.sorted()
    }

    private func labelsFit(at index: Int, beside indices: [Int], width: CGFloat, columnWidth: CGFloat, labelWidth: CGFloat) -> Bool {
        let center = labelCenter(index, width: width, columnWidth: columnWidth, labelWidth: labelWidth)
        return indices.allSatisfy {
            abs(center - labelCenter($0, width: width, columnWidth: columnWidth, labelWidth: labelWidth)) >= labelWidth + 4
        }
    }

    private func labelCenter(_ index: Int, width: CGFloat, columnWidth: CGFloat, labelWidth: CGFloat) -> CGFloat {
        let margin = min(width, labelWidth) / 2
        return min(width - margin, max(margin, columnCenter(index, columnWidth: columnWidth)))
    }

    private func columnCenter(_ index: Int, columnWidth: CGFloat) -> CGFloat {
        markerInset + (CGFloat(index) + 0.5) * columnWidth
    }

    private func columnWidth(for width: CGFloat) -> CGFloat {
        max(0, width - markerInset * 2) / CGFloat(max(1, points.count))
    }

    private func axisLabel(_ month: MoneyMonth, includesYear: Bool) -> String {
        guard includesYear else { return MoneyOperationPresentation.abbreviatedMonth(month, locale: locale) }
        let calendar = MoneyLedger.civilCalendar
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).year(.twoDigits)
        return month.firstDay.date(calendar: calendar).formatted(style)
    }

    private func monthKey(_ month: MoneyMonth) -> String { "\(month.year)-\(month.month)" }

}

struct MoneyChartPointerInput: NSViewRepresentable {
    var dateHandoffOnly = false
    let choose: (CGFloat) -> Void
    var step: ((Int) -> Void)?

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.focusRingType = .none
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.dateHandoffOnly = dateHandoffOnly
        view.choose = choose
        view.step = step
    }

    final class InputView: NSView {
        var dateHandoffOnly = false
        var choose: (CGFloat) -> Void = { _ in }
        var step: ((Int) -> Void)?
        private var hasPointerDown = false

        override var acceptsFirstResponder: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !dateHandoffOnly || window?.firstResponder is NSDatePicker else { return nil }
            return super.hitTest(point)
        }

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard let step, modifiers.isEmpty else {
                super.keyDown(with: event)
                return
            }
            switch event.specialKey {
            case .leftArrow: step(-1)
            case .rightArrow: step(1)
            default: super.keyDown(with: event)
            }
        }

        override func mouseDown(with event: NSEvent) {
            hasPointerDown = true
        }

        override func mouseUp(with event: NSEvent) {
            defer { cancelPointerGesture() }
            let point = convert(event.locationInWindow, from: nil)
            guard hasPointerDown, bounds.contains(point) else { return }
            // The native responder transition finishes any active date edit before selection.
            window?.makeFirstResponder(self)
            choose(point.x)
        }

        func cancelPointerGesture() {
            hasPointerDown = false
        }
    }
}
