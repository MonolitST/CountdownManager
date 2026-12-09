import AppKit
import Combine
import CountdownCore
import SwiftUI

struct MoneyChartPoint: Identifiable {
    enum Bucket: Hashable {
        case day(Day)
        case month(MoneyMonth)
    }

    let bucket: Bucket
    let expenses: Int64
    let income: Int64

    var id: Bucket { bucket }
    var day: Day {
        switch bucket {
        case .day(let day): day
        case .month(let month): month.firstDay
        }
    }
    var month: MoneyMonth {
        switch bucket {
        case .day(let day): MoneyMonth(day)
        case .month(let month): month
        }
    }

    var controlID: String {
        switch bucket {
        case .day(let day): "desktop.money.chart.day.\(Self.key(day))"
        case .month(let month): "desktop.money.chart.month.\(month.year)-\(month.month)"
        }
    }

    static func key(_ day: Day) -> String { "\(day.year)-\(day.month)-\(day.day)" }
}

package struct MoneyChartScale {
    package let step: Double
    private let intervals: Int

    package init(maximum: Int64, intervals: Int = 3) {
        let intervals = max(1, intervals)
        self.intervals = intervals
        guard maximum > 0 else {
            step = 100
            return
        }
        let target = max(1, Double(maximum) / Double(intervals))
        let order = pow(10, floor(log10(target)))
        let rounded = [1, 2, 2.5, 5, 10].lazy.map { (order * $0).rounded(.up) }.first { $0 >= target }
        step = rounded ?? target.rounded(.up)
    }

    package var ticks: [Double] { (0...intervals).reversed().map { step * Double($0) } }

    package func fraction(for cents: Int64) -> Double { Double(cents) / (step * Double(intervals)) }
}

struct MoneyExpenseChart: View {
    @Environment(\.countdownPalette) private var palette
    private enum Lane: String, CaseIterable {
        case expenses, income

        var title: String {
            switch self {
            case .expenses: return AppText.string("money.chart.expensesLane")
            case .income: return AppText.string("money.chart.incomeLane")
            }
        }

        var amount: KeyPath<MoneyChartPoint, Int64> {
            switch self {
            case .expenses: return \.expenses
            case .income: return \.income
            }
        }
    }

    private struct LanePlot: Identifiable {
        let lane: Lane
        let scale: MoneyChartScale

        var id: Lane { lane }
    }

    private struct DateTick: Identifiable {
        let point: MoneyChartPoint
        let title: String
        let center: CGFloat
        let halfWidth: CGFloat

        var id: MoneyChartPoint.ID { point.id }
        var leadingEdge: CGFloat { center - halfWidth }
        var trailingEdge: CGFloat { center + halfWidth }
    }

    let points: [MoneyChartPoint]
    let currentDay: Day
    let isMonthly: Bool
    let expandedMonth: MoneyMonth?
    let allowsHorizontalMonthScrolling: Bool
    let compact: Bool
    let select: (MoneyChartPoint) -> Void
    let back: () -> Void

    @FocusState private var focused: MoneyChartPoint.ID?
    @StateObject private var dateAxisFocus = MoneyChartFocusTarget()
    @State private var restorePlotFocus = false
    @State private var pendingPlotFocus: MoneyChartPoint.ID?
    @State private var monthScrollerStyle = NSScroller.preferredScrollerStyle
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private var plotHeight: CGFloat { compact ? 52 : 78 }
    private var headingHeight: CGFloat { compact ? 17 : 20 }
    private var laneSpacing: CGFloat { compact ? 6 : 10 }
    private var labelHeight: CGFloat { compact ? 17 : 19 }
    private var columnsHeight: CGFloat { 2 * plotHeight + spaceBeforePlot(.income) + labelHeight }
    private let columnSpacing: CGFloat = 2
    private let dateLabelSize: CGFloat = 10
    private let minimumMonthColumnWidth: CGFloat = 60
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var monthScrollerInset: CGFloat {
        monthScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
    private var accent: Color { palette.accent(for: colorScheme, highContrast: highContrast) }
    private var secondary: Color { palette.secondaryInk(for: colorScheme) }
    private var stroke: Color { palette.stroke(for: colorScheme, highContrast: highContrast) }

    var body: some View {
        let lanes = Lane.allCases.map { lane in
            LanePlot(lane: lane, scale: MoneyChartScale(maximum: points.lazy.map { $0[keyPath: lane.amount] }.max() ?? 0))
        }
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            header
            dualPlot(lanes)
            if points.allSatisfy({ $0.expenses == 0 && $0.income == 0 }) {
                Text(AppText.string("money.chart.empty"))
                    .font(.caption)
                    .foregroundStyle(secondary)
            } else if lanes.contains(where: usesSmallMarkers) {
                HStack(spacing: 5) {
                    Circle().fill(accent).frame(width: 5, height: 5).accessibilityHidden(true)
                    Text(AppText.string("money.chart.smallMarkers"))
                        .font(.caption)
                        .foregroundStyle(secondary)
                }
            }
        }
        .padding(compact ? 10 : 14)
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(stroke)
                .allowsHitTesting(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)
            .receive(on: RunLoop.main)) { _ in
                monthScrollerStyle = NSScroller.preferredScrollerStyle
            }
        .onChange(of: expandedMonth) { _ in
            pendingPlotFocus = nil
            guard restorePlotFocus else { return }
            restorePlotFocus = false
            pendingPlotFocus = selectedPoint?.id ?? points.last?.id
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isMonthly ? AppText.string("money.chart.flowByMonth") : AppText.string("money.chart.flowByDay"))
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let expandedMonth {
                    Text(MoneyOperationPresentation.month(expandedMonth, locale: locale))
                        .font(.caption)
                        .foregroundStyle(secondary)
                }
                if !compact {
                    Text(isMonthly ? AppText.string("money.selectMonth") : AppText.string("money.selectDay"))
                        .font(.caption)
                        .foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(AppText.string("money.chart.separateScales"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if expandedMonth != nil {
                Button {
                    restorePlotFocus = DeletionConfirmationFocus.keyboardEventIsCurrent || focused != nil
                    back()
                } label: {
                    Label(AppText.string("money.backToMonths"), systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("desktop.money.chart.back")
                .uiSmokeControl(id: "desktop.money.chart.back", action: back)
            }
        }
    }

    private func dualPlot(_ lanes: [LanePlot]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(lanes) { lane in
                    Color.clear.frame(width: 0, height: spaceBeforePlot(lane.lane))
                    axis(lane.scale)
                }
            }
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lanes) { lane in
                        if lane.lane != .expenses { Color.clear.frame(height: laneSpacing) }
                        laneHeading(lane.lane)
                        grid.uiSmokeControl(id: "desktop.money.chart.lane.\(lane.id.rawValue)")
                    }
                }
                .allowsHitTesting(false)
                VStack(spacing: 0) {
                    Color.clear.frame(width: 0, height: headingHeight)
                    if allowsHorizontalMonthScrolling {
                        GeometryReader { proxy in
                            let minimumWidth = CGFloat(points.count) * (minimumMonthColumnWidth + columnSpacing) - columnSpacing
                            if minimumWidth > proxy.size.width {
                                scrollingColumns(lanes)
                            } else {
                                fittedColumns(lanes)
                            }
                        }
                        .frame(height: columnsHeight + monthScrollerInset)
                    } else {
                        fittedColumns(lanes)
                    }
                }
            }
        }
    }

    private func fittedColumns(_ lanes: [LanePlot]) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let pitch = (width + columnSpacing) / CGFloat(max(1, points.count))
            HStack(alignment: .top, spacing: columnSpacing) {
                ForEach(points) { point in
                    column(point, lanes: lanes, showsTick: false)
                        .frame(width: max(0, pitch - columnSpacing))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                if !points.isEmpty {
                    MoneyChartPointerInput(dateHandoffOnly: true, choose: { x in
                        selectAfterDateEditing(at: x, width: width)
                    })
                    .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                fittedDateAxis(width: width, pitch: pitch)
            }
        }
        .frame(height: columnsHeight)
        .onMoveCommand { moveFocus($0, revealsColumn: false) }
    }

    private func fittedDateAxis(width: CGFloat, pitch: CGFloat) -> some View {
        let ticks = fittedDateTicks(width: width, pitch: pitch)
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(ticks) { tick in
                Button {
                    selectFromDateAxis(tick.point)
                } label: {
                    dateLabel(tick.title, selected: isSelected(tick.point))
                        .fixedSize()
                        .frame(width: tick.halfWidth * 2, height: labelHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)
                .uiSmokeControl(id: "desktop.money.chart.date-tick.\(MoneyChartPoint.key(tick.point.day))", value: { tick.title })
                .position(x: tick.center, y: labelHeight / 2)
            }
        }
        .frame(height: labelHeight)
        .uiSmokeControl(id: "desktop.money.chart.date-axis")
        .overlay {
            if !ticks.isEmpty {
                let printed = { (x: CGFloat) in ticks.first { $0.leadingEdge <= x && x <= $0.trailingEdge }?.point }
                let target = { (x: CGFloat) in printed(x) ?? fittedPoint(at: x, width: width) }
                // A printed date can exceed its bar. Focus the same native responder
                // after a normal button click and during the date-field handoff.
                MoneyChartPointerInput(dateHandoffOnly: true, choose: { x in
                    if let point = target(x) { selectFromDateAxis(point) }
                }, step: { offset in
                    guard !isMonthly, let current = points.firstIndex(where: isSelected),
                          points.indices.contains(current + offset) else { return }
                    select(points[current + offset])
                }, targetAtX: { x in
                    target(x).map { AnyHashable($0.id) }
                }, focusTarget: dateAxisFocus)
                .accessibilityHidden(true)
            }
        }
    }

    private func selectFromDateAxis(_ point: MoneyChartPoint) {
        pendingPlotFocus = nil
        restorePlotFocus = false
        select(point)
        dateAxisFocus.takeFocus()
    }

    private func fittedDateTicks(width: CGFloat, pitch: CGFloat) -> [DateTick] {
        let font = NSFont.systemFont(ofSize: dateLabelSize, weight: .semibold)
        let candidates = points.enumerated().compactMap { index, point -> DateTick? in
            guard showsTick(at: index) else { return nil }
            let title = tickLabel(point)
            let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 1
            guard textWidth <= width else { return nil }
            let halfWidth = textWidth / 2
            let columnCenter = (CGFloat(index) + 0.5) * pitch - columnSpacing / 2
            let center = min(max(halfWidth, columnCenter), width - halfWidth)
            return DateTick(point: point, title: title, center: center, halfWidth: halfWidth)
        }
        guard let last = candidates.last else { return [] }
        let gap: CGFloat = 4
        var visible: [DateTick] = []
        for tick in candidates.dropLast() {
            let previousEdge = visible.last?.trailingEdge ?? -gap
            if tick.leadingEdge >= previousEdge + gap && tick.trailingEdge + gap <= last.leadingEdge {
                visible.append(tick)
            }
        }
        return visible + [last]
    }

    private func scrollingColumns(_ lanes: [LanePlot]) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: columnSpacing) {
                    ForEach(points) { point in
                        column(point, lanes: lanes, showsTick: true)
                            .frame(width: minimumMonthColumnWidth)
                            .overlay {
                                MoneyChartPointerInput(dateHandoffOnly: true, choose: { _ in
                                    selectAfterDateEditing(point)
                                })
                                .accessibilityHidden(true)
                            }
                            .id(point.id)
                    }
                }
            }
            .onAppear {
                if let target = selectedPoint ?? points.last { reader.scrollTo(target.id) }
            }
            .onChange(of: MoneyMonth(currentDay)) { _ in
                if let target = selectedPoint { reader.scrollTo(target.id) }
            }
            .onChange(of: pendingPlotFocus) { target in
                if let target { reader.scrollTo(target) }
            }
            .onMoveCommand { moveFocus($0, revealsColumn: true) }
        }
    }

    private func selectAfterDateEditing(at x: CGFloat, width: CGFloat) {
        if let point = fittedPoint(at: x, width: width) {
            selectAfterDateEditing(point)
        }
    }

    private func fittedPoint(at x: CGFloat, width: CGFloat) -> MoneyChartPoint? {
        guard !points.isEmpty, x >= 0, x <= width else { return nil }
        let pitch = (width + columnSpacing) / CGFloat(points.count)
        guard pitch > columnSpacing else { return nil }
        let index = Int(x / pitch)
        guard points.indices.contains(index), x - CGFloat(index) * pitch < pitch - columnSpacing else { return nil }
        return points[index]
    }

    private func selectAfterDateEditing(_ point: MoneyChartPoint) {
        pendingPlotFocus = nil
        restorePlotFocus = isMonthly
        select(point)
        focused = point.id
    }

    private func selectFromButton(_ point: MoneyChartPoint) {
        pendingPlotFocus = nil
        if isMonthly { restorePlotFocus = DeletionConfirmationFocus.keyboardEventIsCurrent || focused == point.id }
        select(point)
    }

    private var selectedPoint: MoneyChartPoint? { points.last(where: isSelected) }

    private func laneHeading(_ lane: Lane) -> some View {
        let point = selectedPoint
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(lane.title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let point {
                let amount = MoneyAmount.format(point[keyPath: lane.amount], locale: locale)
                Text(amount)
                    .monospacedDigit()
                    .foregroundStyle(lane == .income && point.income > 0
                        ? ink(for: lane) : palette.ink(for: colorScheme))
                    .uiSmokeControl(id: "desktop.money.chart.selected.\(lane.rawValue)", value: { amount })
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
        .frame(height: headingHeight, alignment: .top)
    }

    private func spaceBeforePlot(_ lane: Lane) -> CGFloat {
        headingHeight + (lane == .expenses ? 0 : laneSpacing)
    }

    private func axis(_ scale: MoneyChartScale) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(scale.ticks, id: \.self) { tick in
                Text((tick / 100).formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))
                    .font(.system(size: 10))
                    .monospacedDigit()
                if tick != 0 { Spacer(minLength: 0) }
            }
        }
        .foregroundStyle(secondary)
        .frame(height: plotHeight + 12)
        .offset(y: -6)
        .frame(height: plotHeight, alignment: .top)
        .accessibilityHidden(true)
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0..<4) { index in
                Rectangle().fill(stroke).frame(height: 1)
                if index < 3 { Spacer(minLength: 0) }
            }
        }
        .frame(height: plotHeight)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func column(_ point: MoneyChartPoint, lanes: [LanePlot], showsTick: Bool) -> some View {
        let selected = isSelected(point)
        let title = isMonthly ? MoneyOperationPresentation.month(point.month, locale: locale) :
            MoneyOperationPresentation.date(point.day, locale: locale)
        let id = point.controlID
        let spent = MoneyAmount.format(point.expenses, locale: locale)
        let received = MoneyAmount.format(point.income, locale: locale)
        let summary = AppText.string("money.chart.amounts", spent, received)
        return Button {
            selectFromButton(point)
        } label: {
            VStack(spacing: 0) {
                ForEach(lanes) { lane in
                    if lane.lane != .expenses { Color.clear.frame(height: spaceBeforePlot(lane.lane)) }
                    bar(point[keyPath: lane.lane.amount], in: lane, selected: selected)
                }
                columnDateLabel(point, showsTick: showsTick, selected: selected)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: point.id)
        .help(AppText.string("money.range", title, summary))
        .accessibilityLabel(title)
        .accessibilityValue(summary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: { select(point) }, value: { spent })
        .task(id: pendingPlotFocus == point.id) {
            // The next keyboard target can be realized by the scrolling stack after the key event.
            guard pendingPlotFocus == point.id else { return }
            focused = point.id
            pendingPlotFocus = nil
        }
    }

    @ViewBuilder private func columnDateLabel(_ point: MoneyChartPoint, showsTick: Bool, selected: Bool) -> some View {
        if showsTick {
            let label = dateLabel(tickLabel(point), selected: selected).frame(height: labelHeight)
            if point.id == points.last?.id { label.uiSmokeControl(id: "desktop.money.chart.date-axis") }
            else { label }
        } else {
            Color.clear.frame(height: labelHeight)
        }
    }

    private func dateLabel(_ title: String, selected: Bool) -> some View {
        Text(title)
            .font(.system(size: dateLabelSize, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? accent : secondary)
            .lineLimit(1)
    }

    private func bar(_ amount: Int64, in plot: LanePlot, selected: Bool) -> some View {
        let color = ink(for: plot.lane)
        return GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Color.clear
                if usesDot(amount, scale: plot.scale) {
                    Circle().fill(color).frame(width: 5, height: 5)
                } else if amount > 0 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color.opacity(selected || highContrast ? 1 : 0.76))
                        .frame(width: min(28, proxy.size.width * 0.70),
                               height: plotHeight * CGFloat(plot.scale.fraction(for: amount)))
                }
            }
            .background(selected ? palette.accentSurface(for: colorScheme, highContrast: highContrast) : .clear,
                        in: RoundedRectangle(cornerRadius: 3))
        }
        .frame(height: plotHeight)
    }

    private func ink(for lane: Lane) -> Color {
        switch lane {
        case .expenses:
            return palette.color("money.period_chart.expense", for: colorScheme, highContrast: highContrast, fallback: accent)
        case .income:
            return palette.color("money.period_chart.income", for: colorScheme, highContrast: highContrast,
                                 fallback: palette.incomeInk(for: colorScheme, highContrast: highContrast))
        }
    }

    private func isSelected(_ point: MoneyChartPoint) -> Bool {
        isMonthly ? point.month.contains(currentDay) : currentDay == point.day
    }

    private func showsTick(at index: Int) -> Bool {
        if points.count <= 12 { return true }
        if index == points.count - 1 { return true }
        return index.isMultiple(of: 6) && index < points.count - 3
    }

    private func tickLabel(_ point: MoneyChartPoint) -> String {
        if allowsHorizontalMonthScrolling {
            let calendar = MoneyLedger.civilCalendar
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .month(.abbreviated).year(.twoDigits)
            return point.day.date(calendar: calendar).formatted(style)
        }
        if isMonthly { return MoneyOperationPresentation.abbreviatedMonth(point.month, locale: locale) }
        if points.count == 1 { return MoneyOperationPresentation.date(point.day, locale: locale, includeYear: false) }
        return point.day.day.formatted(.number.locale(locale))
    }

    private func usesSmallMarkers(in plot: LanePlot) -> Bool {
        points.contains { usesDot($0[keyPath: plot.lane.amount], scale: plot.scale) }
    }

    private func usesDot(_ amount: Int64, scale: MoneyChartScale) -> Bool {
        amount > 0 && scale.fraction(for: amount) * plotHeight < 1
    }

    private func moveFocus(_ direction: MoveCommandDirection, revealsColumn: Bool) {
        guard direction == .left || direction == .right,
              let target = pendingPlotFocus ?? focused,
              let index = points.lastIndex(where: { $0.id == target }) else { return }
        let next = index + (direction == .left ? -1 : 1)
        guard points.indices.contains(next) else { return }
        let point = points[next]
        if !isMonthly { select(point) }
        if revealsColumn { pendingPlotFocus = point.id } else { focused = point.id }
    }
}
