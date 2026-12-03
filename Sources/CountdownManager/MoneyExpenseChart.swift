import CountdownCore
import SwiftUI

struct MoneyChartPoint: Identifiable {
    let day: Day
    let expenses: Int64

    var id: String { Self.key(day) }

    static func key(_ day: Day) -> String { "\(day.year)-\(day.month)-\(day.day)" }
}

package struct MoneyChartScale {
    package let step: Double

    package init(maximum: Int64) {
        guard maximum > 0 else {
            step = 100
            return
        }
        let target = max(1, Double(maximum) / 3)
        let order = pow(10, floor(log10(target)))
        let rounded = [1, 2, 2.5, 5, 10].lazy.map { (order * $0).rounded(.up) }.first { $0 >= target }
        step = rounded ?? target.rounded(.up)
    }

    package var ticks: [Double] { [step * 3, step * 2, step, 0] }

    package func fraction(for cents: Int64) -> Double { Double(cents) / (step * 3) }
}

struct MoneyExpenseChart: View {
    let points: [MoneyChartPoint]
    let currentDay: Day
    let isMonthly: Bool
    let expandedMonth: MoneyMonth?
    let select: (MoneyChartPoint) -> Void
    let back: () -> Void

    @FocusState private var focused: String?
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private let plotHeight: CGFloat = 145
    private let labelHeight: CGFloat = 19
    private var scale: MoneyChartScale { MoneyChartScale(maximum: points.map(\.expenses).max() ?? 0) }
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var accent: Color { AuroraInstrument.accent(for: colorScheme, highContrast: highContrast) }
    private var secondary: Color { AuroraInstrument.secondaryInk(for: colorScheme) }
    private var stroke: Color { AuroraInstrument.stroke(for: colorScheme, highContrast: highContrast) }

    var body: some View {
        let scale = scale
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack(alignment: .top, spacing: 8) {
                axis(scale)
                ZStack(alignment: .top) {
                    grid
                    HStack(alignment: .top, spacing: 2) {
                        ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                            column(point, scale: scale, showsTick: showsTick(at: index))
                        }
                    }
                    .onMoveCommand(perform: moveFocus)
                }
            }
            if points.allSatisfy({ $0.expenses == 0 }) {
                Text(AppText.string("money.noExpenses"))
                    .font(.caption)
                    .foregroundStyle(secondary)
            } else if points.contains(where: { usesDot($0, scale: scale) }) {
                HStack(spacing: 5) {
                    Circle().fill(accent).frame(width: 5, height: 5).accessibilityHidden(true)
                    Text(AppText.string("money.smallExpenseMarkers"))
                        .font(.caption)
                        .foregroundStyle(secondary)
                }
            }
        }
        .padding(14)
        .background(AuroraInstrument.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(stroke)
                .allowsHitTesting(false)
        }
        .onChange(of: expandedMonth) { _ in
            // A keyboard drill-down or return keeps a sensible point as the next action.
            guard DeletionConfirmationFocus.keyboardEventIsCurrent || focused != nil else { return }
            focused = points.first(where: isSelected)?.id ?? points.last?.id
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isMonthly ? AppText.string("money.expensesByMonth") : AppText.string("money.expensesByDay"))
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
            }
            Spacer(minLength: 0)
            if expandedMonth != nil {
                Button(action: back) {
                    Label(AppText.string("money.backToMonths"), systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("desktop.money.chart.back")
                .uiSmokeControl(id: "desktop.money.chart.back", action: back)
            }
            Text("₽").font(.caption).foregroundStyle(secondary).accessibilityHidden(true)
        }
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
        .accessibilityHidden(true)
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0..<4) { index in
                Rectangle().fill(stroke).frame(height: 1)
                if index < 3 { Spacer(minLength: 0) }
            }
        }
        .frame(height: plotHeight + 1)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func column(_ point: MoneyChartPoint, scale: MoneyChartScale, showsTick: Bool) -> some View {
        let selected = isSelected(point)
        let title = isMonthly ? MoneyOperationPresentation.month(MoneyMonth(point.day), locale: locale) :
            MoneyOperationPresentation.date(point.day, locale: locale)
        let id = "desktop.money.chart." + (isMonthly ? "month.\(point.day.year)-\(point.day.month)" : "day.\(point.id)")
        let amount = MoneyAmount.format(point.expenses, locale: locale)
        return Button { select(point) } label: {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        Color.clear
                        if usesDot(point, scale: scale) {
                            Circle().fill(accent).frame(width: 5, height: 5)
                        } else if point.expenses > 0 {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(accent.opacity(selected || highContrast ? 1 : 0.67))
                                .frame(width: min(28, proxy.size.width * 0.70),
                                       height: plotHeight * CGFloat(scale.fraction(for: point.expenses)))
                        }
                    }
                }
                .frame(height: plotHeight)
                Text(showsTick ? tickLabel(point) : "")
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? accent : secondary)
                    .lineLimit(1)
                    .frame(height: labelHeight)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .background(selected ? AuroraInstrument.accentSurface(for: colorScheme, highContrast: highContrast) : .clear,
                        in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: point.id)
        .help(AppText.string("money.range", title, amount))
        .accessibilityLabel(title)
        .accessibilityValue(amount)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
        .uiSmokeControl(id: id, action: { select(point) }, value: { amount })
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

    private func usesDot(_ point: MoneyChartPoint, scale: MoneyChartScale) -> Bool {
        point.expenses > 0 && scale.fraction(for: point.expenses) * plotHeight < 1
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
