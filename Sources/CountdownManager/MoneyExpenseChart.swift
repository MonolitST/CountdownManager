import CountdownCore
import SwiftUI

struct MoneyChartPoint: Identifiable {
    let day: Day
    let expenses: Int64
    let income: Int64

    var id: String { Self.key(day) }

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

    let points: [MoneyChartPoint]
    let currentDay: Day
    let isMonthly: Bool
    let expandedMonth: MoneyMonth?
    let select: (MoneyChartPoint) -> Void
    let back: () -> Void

    @FocusState private var focused: String?
    @State private var restorePlotFocus = false
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private let plotHeight: CGFloat = 78
    private let headingHeight: CGFloat = 20
    private let laneSpacing: CGFloat = 10
    private let labelHeight: CGFloat = 19
    private let columnSpacing: CGFloat = 2
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var accent: Color { palette.accent(for: colorScheme, highContrast: highContrast) }
    private var secondary: Color { palette.secondaryInk(for: colorScheme) }
    private var stroke: Color { palette.stroke(for: colorScheme, highContrast: highContrast) }

    var body: some View {
        let lanes = Lane.allCases.map { lane in
            LanePlot(lane: lane, scale: MoneyChartScale(maximum: points.lazy.map { $0[keyPath: lane.amount] }.max() ?? 0))
        }
        VStack(alignment: .leading, spacing: 10) {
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
        .padding(14)
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(stroke)
                .allowsHitTesting(false)
        }
        .onChange(of: expandedMonth) { _ in
            guard restorePlotFocus else { return }
            restorePlotFocus = false
            focused = points.first(where: isSelected)?.id ?? points.last?.id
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
                Text(isMonthly ? AppText.string("money.selectMonth") : AppText.string("money.selectDay"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                    HStack(alignment: .top, spacing: columnSpacing) {
                        ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                            column(point, lanes: lanes, showsTick: showsTick(at: index))
                        }
                    }
                    .overlay {
                        if !points.isEmpty {
                            GeometryReader { proxy in
                                MoneyChartPointerInput(dateHandoffOnly: true, choose: { x in
                                    selectAfterDateEditing(at: x, width: proxy.size.width)
                                })
                            }
                            .accessibilityHidden(true)
                        }
                    }
                    .onMoveCommand(perform: moveFocus)
                }
            }
        }
    }

    private func selectAfterDateEditing(at x: CGFloat, width: CGFloat) {
        let pitch = (width + columnSpacing) / CGFloat(points.count)
        guard pitch > columnSpacing else { return }
        let index = Int(x / pitch)
        guard points.indices.contains(index), x - CGFloat(index) * pitch < pitch - columnSpacing else { return }
        let point = points[index]
        restorePlotFocus = isMonthly
        select(point)
        focused = point.id
    }

    private func laneHeading(_ lane: Lane) -> some View {
        let point = points.first(where: isSelected)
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
        let title = isMonthly ? MoneyOperationPresentation.month(MoneyMonth(point.day), locale: locale) :
            MoneyOperationPresentation.date(point.day, locale: locale)
        let id = "desktop.money.chart." + (isMonthly ? "month.\(point.day.year)-\(point.day.month)" : "day.\(point.id)")
        let spent = MoneyAmount.format(point.expenses, locale: locale)
        let received = MoneyAmount.format(point.income, locale: locale)
        let summary = AppText.string("money.chart.amounts", spent, received)
        return Button {
            if isMonthly { restorePlotFocus = DeletionConfirmationFocus.keyboardEventIsCurrent || focused == point.id }
            select(point)
        } label: {
            VStack(spacing: 0) {
                ForEach(lanes) { lane in
                    if lane.lane != .expenses { Color.clear.frame(height: spaceBeforePlot(lane.lane)) }
                    bar(point[keyPath: lane.lane.amount], in: lane, selected: selected)
                }
                Text(showsTick ? tickLabel(point) : "")
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? accent : secondary)
                    .lineLimit(1)
                    .frame(height: labelHeight)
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
        // A month and its first day have the same date but represent different actions.
        .id(id)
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
        isMonthly ? MoneyMonth(point.day).contains(currentDay) : currentDay == point.day
    }

    private func showsTick(at index: Int) -> Bool {
        if points.count <= 12 { return true }
        if index == points.count - 1 { return true }
        return index.isMultiple(of: 6) && index < points.count - 3
    }

    private func tickLabel(_ point: MoneyChartPoint) -> String {
        if isMonthly { return MoneyOperationPresentation.abbreviatedMonth(MoneyMonth(point.day), locale: locale) }
        if points.count == 1 { return MoneyOperationPresentation.date(point.day, locale: locale, includeYear: false) }
        return point.day.day.formatted(.number.locale(locale))
    }

    private func usesSmallMarkers(in plot: LanePlot) -> Bool {
        points.contains { usesDot($0[keyPath: plot.lane.amount], scale: plot.scale) }
    }

    private func usesDot(_ amount: Int64, scale: MoneyChartScale) -> Bool {
        amount > 0 && scale.fraction(for: amount) * plotHeight < 1
    }

    private func moveFocus(_ direction: MoveCommandDirection) {
        guard direction == .left || direction == .right,
              let focused, let index = points.firstIndex(where: { $0.id == focused }) else { return }
        let next = index + (direction == .left ? -1 : 1)
        guard points.indices.contains(next) else { return }
        let point = points[next]
        if !isMonthly { select(point) }
        self.focused = point.id
    }
}
