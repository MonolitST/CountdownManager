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
    private let monthLabelFontSize: CGFloat = 11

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
        let maximum = points.lazy.map { max($0.totals.expenses, $0.totals.income) }.max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack(spacing: 5) {
                seriesButton("expenses", color: expenseInk, isOn: $showsExpenses)
                seriesButton("income", color: incomeInk, isOn: $showsIncome)
            }
            if let selected {
                selectedReadout(selected, maximum: maximum)
            }
            timeline(selected, maximum: maximum)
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                headerTitle.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                rangePicker
            }
            VStack(alignment: .leading, spacing: 8) {
                headerTitle
                rangePicker
            }
        }
    }

    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AppText.string("money.history.chartTitle"))
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(AppText.string("money.history.subtitle"))
                .font(.caption)
                .foregroundStyle(secondary)
        }
    }

    private var rangePicker: some View {
        Picker(AppText.string("money.history.range"), selection: Binding(get: { range }, set: changeRange)) {
            ForEach(MoneyHistoryRange.allCases) { option in
                Text(rangeTitle(option)).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .tint(palette.selectedSegment(for: colorScheme, highContrast: highContrast))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("desktop.money.history.range")
        .uiSmokeControl(id: "desktop.money.history.range", value: { range.rawValue })
        .uiSmokeControl(id: "desktop.money.history.range.threeMonths", action: { changeRange(.threeMonths) })
        .uiSmokeControl(id: "desktop.money.history.range.sixMonths", action: { changeRange(.sixMonths) })
        .uiSmokeControl(id: "desktop.money.history.range.twelveMonths", action: { changeRange(.twelveMonths) })
        .uiSmokeControl(id: "desktop.money.history.range.all", action: { changeRange(.all) })
    }

    private func rangeTitle(_ option: MoneyHistoryRange) -> String {
        switch option {
        case .threeMonths: AppText.string("money.period.threeMonths")
        case .sixMonths: AppText.string("money.period.sixMonths")
        case .twelveMonths: AppText.string("money.period.twelveMonths")
        case .all: AppText.string("money.period.all")
        }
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

    private func selectedReadout(_ point: MoneyMonthlyHistory.Point, maximum: Int64) -> some View {
        // Base the arrangement on the range, with room for two fractional digits in every month.
        let sample = MoneyAmount.format(maximum.isMultiple(of: 100) ? maximum + 1 : maximum, locale: locale)
        return VStack(alignment: .leading, spacing: 5) {
            Text(periodLabel(point.month))
                .font(.caption)
                .foregroundStyle(secondary)
                .accessibilityIdentifier("desktop.money.history.selected-month")
                .uiSmokeControl(id: "desktop.money.history.selected-month", value: { monthKey(point.month) })
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    selectedAmounts(point.totals, reserving: sample)
                }
                VStack(alignment: .leading, spacing: 5) {
                    selectedAmounts(point.totals, reserving: nil)
                }
            }
        }
        .frame(minHeight: 55, alignment: .topLeading)
    }

    @ViewBuilder
    private func selectedAmounts(_ totals: MoneyTotals, reserving sample: String?) -> some View {
        if showsExpenses {
            amountReadout("expenses", amount: totals.expenses, color: expenseInk, reserving: sample)
        }
        if showsIncome {
            amountReadout("income", amount: totals.income, color: incomeInk, reserving: sample)
        }
    }

    private func amountReadout(_ key: String, amount: Int64, color: Color, reserving sample: String?) -> some View {
        let formatted = MoneyAmount.format(amount, locale: locale)
        let id = "desktop.money.history.selected.\(key)"
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(seriesTitle(key))
                .font(.caption)
                .foregroundStyle(secondary)
            ZStack(alignment: .leading) {
                if let sample { Text(sample).hidden().accessibilityHidden(true) }
                Text(formatted)
                    .foregroundStyle(color)
                    .accessibilityIdentifier(id)
                    .uiSmokeControl(id: id, value: { formatted })
            }
            .font(.system(size: 18, weight: .semibold))
            .monospacedDigit()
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

    private func timeline(_ selected: MoneyMonthlyHistory.Point?, maximum: Int64) -> some View {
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
            ForEach(monthTicks(at: proxy.size.width), id: \.month) { tick in
                let isFirst = tick.month == points.first?.month
                let isSelected = tick.month == selectedMonth
                Text(tick.label)
                    .font(.system(size: monthLabelFontSize, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected && showsLines ? expenseInk : secondary)
                    .lineLimit(1)
                    .frame(width: tick.width)
                    .accessibilityLabel(MoneyOperationPresentation.month(tick.month, locale: locale))
                    .accessibilityHidden(!isFirst)
                    .accessibilityIdentifier(isFirst ? "desktop.money.history.first-month" : "")
                    .uiSmokeControl(id: "desktop.money.history.tick.\(monthKey(tick.month))")
                    .position(x: tick.center, y: labelHeight / 2)
            }
        }
        .frame(height: labelHeight)
        .uiSmokeControl(id: "desktop.money.history.first-month", value: { points.first.map { monthKey($0.month) } })
    }

    private struct MonthTick {
        let month: MoneyMonth
        let label: String
        let center: CGFloat
        let width: CGFloat

        var leading: CGFloat { center - width / 2 }
        var trailing: CGFloat { center + width / 2 }
    }

    private func monthTicks(at width: CGFloat) -> [MonthTick] {
        guard width.isFinite, width > 0,
              let firstMonth = points.first?.month, let lastMonth = points.last?.month else { return [] }
        let columnWidth = columnWidth(for: width)
        let includesYear = firstMonth.year != lastMonth.year
        // Reserve the highlighted label's width so selection only changes its appearance.
        let font = NSFont.systemFont(ofSize: monthLabelFontSize, weight: .semibold)
        func tick(at index: Int) -> MonthTick {
            let month = points[index].month
            let label = axisLabel(month, includesYear: includesYear)
            let measure = (label as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
            let labelWidth = min(width, measure + 1)
            let margin = labelWidth / 2
            let center = min(width - margin, max(margin, columnCenter(index, columnWidth: columnWidth)))
            return MonthTick(month: month, label: label, center: center, width: labelWidth)
        }

        let first = tick(at: 0)
        let lastIndex = points.count - 1
        guard lastIndex > 0, columnWidth > 0 else { return [first] }
        let last = tick(at: lastIndex)
        let gap: CGFloat = 4
        guard first.trailing + gap <= last.leading else { return [first] }

        let step = max(1, Int(ceil((max(first.width, last.width) + gap) / columnWidth)))
        var ticks = [first]
        var trailing = first.trailing
        for index in stride(from: step, to: lastIndex, by: step) {
            let candidate = tick(at: index)
            if trailing + gap <= candidate.leading, candidate.trailing + gap <= last.leading {
                ticks.append(candidate)
                trailing = candidate.trailing
            }
        }
        ticks.append(last)
        return ticks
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

final class MoneyChartFocusTarget: ObservableObject {
    weak var view: NSView?

    @MainActor func takeFocus() {
        guard let view, let window = view.window, window.isKeyWindow, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }
}

struct MoneyChartPointerInput: NSViewRepresentable {
    var dateHandoffOnly = false
    let choose: (CGFloat) -> Void
    var step: ((Int) -> Void)?
    var targetAtX: ((CGFloat) -> AnyHashable?)?
    var focusTarget: MoneyChartFocusTarget?

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.focusRingType = .none
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.dateHandoffOnly = dateHandoffOnly
        view.choose = choose
        view.step = step
        view.targetAtX = targetAtX
        focusTarget?.view = view
        view.isPointerFocusOnly = focusTarget != nil
        view.isEnabled = context.environment.isEnabled
    }

    final class InputView: NSView {
        private enum Press {
            case plot
            case target(AnyHashable)
        }

        var isEnabled = false {
            didSet {
                guard oldValue != isEnabled, !isEnabled else { return }
                cancelPointerGesture()
                if let window, window.firstResponder === self {
                    window.makeFirstResponder(nil)
                }
            }
        }
        var dateHandoffOnly = false
        var choose: (CGFloat) -> Void = { _ in }
        var step: ((Int) -> Void)?
        var targetAtX: ((CGFloat) -> AnyHashable?)?
        var isPointerFocusOnly = false
        private var press: Press?

        override var acceptsFirstResponder: Bool { isEnabled }
        override var canBecomeKeyView: Bool { !isPointerFocusOnly && super.canBecomeKeyView }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard isEnabled, !dateHandoffOnly || window?.firstResponder is NSDatePicker else { return nil }
            return super.hitTest(point)
        }

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard isEnabled, let step, modifiers.isEmpty else {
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
            let point = convert(event.locationInWindow, from: nil)
            guard isEnabled, bounds.contains(point) else {
                cancelPointerGesture()
                return
            }
            if let targetAtX {
                press = targetAtX(point.x).map(Press.target)
            } else {
                press = .plot
            }
        }

        override func mouseUp(with event: NSEvent) {
            defer { cancelPointerGesture() }
            let point = convert(event.locationInWindow, from: nil)
            guard isEnabled, let press, bounds.contains(point) else { return }
            if case .target(let pressedTarget) = press, targetAtX?(point.x) != pressedTarget { return }
            // The native responder transition finishes any active date edit before selection.
            window?.makeFirstResponder(self)
            choose(point.x)
        }

        func cancelPointerGesture() {
            press = nil
        }
    }
}
