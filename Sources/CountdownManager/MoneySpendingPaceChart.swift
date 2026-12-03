import AppKit
import CountdownCore
import SwiftUI

struct MoneySpendingPaceChart: View {
    let history: MoneySpendingPace
    let selectedDay: Day
    @Binding var visibleEndDay: Day?
    let select: (Day) -> Void
    let endDateEditing: () -> Void

    @State private var partialDay = 0.0
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    private let plotHeight: CGFloat = 156
    private let labelHeight: CGFloat = 22
    private let markerRadius: CGFloat = 4
    private let visibleDayLimit = 30
    private var gridHeight: CGFloat { plotHeight - markerRadius * 2 }
    private var calendar: Calendar { MoneyLedger.civilCalendar }
    private var lastOffset: Int { offset(of: history.today) }
    private var dayCount: Int { min(visibleDayLimit, lastOffset + 1) }
    private var earliestEndOffset: Int { dayCount - 1 }
    private var viewCanScroll: Bool { earliestEndOffset < lastOffset }
    private var isAtToday: Bool { position == Double(lastOffset) && selectedDay == history.today }
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var accent: Color { AuroraInstrument.accentInk(for: colorScheme, highContrast: highContrast) }
    private var secondary: Color { AuroraInstrument.secondaryInk(for: colorScheme) }
    private var stroke: Color { AuroraInstrument.stroke(for: colorScheme, highContrast: highContrast) }

    private var position: Double { bounded(Double(offset(of: visibleEndDay ?? history.today)) + partialDay) }
    private var endOffset: Int { Int(position.rounded()) }
    private var startOffset: Int { endOffset - dayCount + 1 }
    private var firstDay: Day { day(at: startOffset) }
    private var lastDay: Day { day(at: endOffset) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let point = history.point(on: selectedDay) {
                selectedReadout(point)
            }
            if !history.hasExpenses {
                Text(AppText.string("money.noExpenses"))
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
            timeline
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AuroraInstrument.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(stroke)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop.money.pace.chart")
        .uiSmokeControl(id: "desktop.money.pace.chart", value: { MoneyChartPoint.key(lastDay) })
        .uiSmokeControl(id: "desktop.money.pace.visible-start", value: { MoneyChartPoint.key(firstDay) })
        .onAppear { revealIfNeeded(selectedDay) }
        .onChange(of: selectedDay) { revealIfNeeded($0) }
        .onChange(of: history.firstDay) { _ in
            partialDay = 0
            revealIfNeeded(selectedDay)
        }
        .onChange(of: history.today) { today in
            partialDay = 0
            if visibleEndDay == nil,
               let selectedWindowEnd = MoneyLedger.adjacentDay(selectedDay, by: visibleDayLimit - 1),
               selectedWindowEnd < today {
                visibleEndDay = selectedWindowEnd
            } else {
                revealIfNeeded(selectedDay)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(AppText.string("money.pace.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("money.pace.subtitle"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(AppText.string("money.pace.jumpToday"), action: jumpToToday)
                .buttonStyle(.borderless)
                .disabled(isAtToday)
                .opacity(isAtToday ? 0.45 : 1)
                .accessibilityIdentifier("desktop.money.pace.today")
                .uiSmokeControl(id: "desktop.money.pace.today", action: jumpToToday)
        }
    }

    private func selectedReadout(_ point: MoneySpendingPace.Point) -> some View {
        let amount = MoneyAmount.format(point.average, locale: locale)
        let date = MoneyOperationPresentation.date(point.day, locale: locale)
        let first = MoneyLedger.adjacentDay(point.day, by: -6) ?? MoneyLedger.firstSupportedDay
        return VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    readoutDate(date).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    readoutAmount(amount).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 3) {
                    readoutDate(date)
                    readoutAmount(amount)
                }
            }
            .uiSmokeControl(id: "desktop.money.pace.selection", value: { amount })
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(AppText.string("money.pace.calculationPeriod"))
                    .fontWeight(.semibold)
                Text(dateRange(from: first, through: point.day))
            }
            .font(.caption)
            .foregroundStyle(secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("desktop.money.pace.selection")
    }

    private func readoutDate(_ date: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(AppText.string("money.pace.selectedDay"))
                .font(.caption)
                .foregroundStyle(secondary)
            Text(date).font(.system(size: 12, weight: .semibold))
        }
    }

    private func readoutAmount(_ amount: String) -> some View {
        Text(AppText.string("money.pace.perDay", amount))
            .font(.system(size: 14, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(accent)
    }

    private var timeline: some View {
        let scale = MoneyChartScale(maximum: history.maximumAverage)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 7) {
                Text(AppText.string("money.pace.currencyPerDay"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
                axis(scale)
            }
            VStack(alignment: .leading, spacing: 7) {
                visiblePeriod
                plot(scale)
                Text(AppText.string("money.pace.historyLabel"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                Slider(value: Binding(get: { position }, set: { moveViewport(to: $0) }),
                       in: Double(earliestEndOffset)...Double(max(earliestEndOffset + 1, lastOffset))) {
                    Text(AppText.string("money.pace.history"))
                }
                .labelsHidden()
                .controlSize(.small)
                .disabled(!viewCanScroll)
                .accessibilityValue(rangeLabel)
                HStack {
                    Text(MoneyOperationPresentation.date(history.firstDay, locale: locale))
                    Spacer(minLength: 8)
                    Text(AppText.string("money.period.today"))
                }
                .font(.caption)
                .foregroundStyle(secondary)
                .accessibilityHidden(true)
            }
        }
    }

    private var visiblePeriod: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(AppText.string("money.pace.visiblePeriod"))
                .fontWeight(.semibold)
            Text(rangeLabel)
        }
        .font(.caption)
        .foregroundStyle(secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    private func axis(_ scale: MoneyChartScale) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(scale.ticks, id: \.self) { tick in
                Text((tick / 100).formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))
                    .monospacedDigit()
                    .fixedSize()
                if tick != 0 { Spacer(minLength: 0) }
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(secondary)
        .frame(height: gridHeight + 12)
        .offset(y: markerRadius - 6)
        .accessibilityHidden(true)
    }

    private var rangeLabel: String { dateRange(from: firstDay, through: lastDay) }

    private func dateRange(from first: Day, through last: Day) -> String {
        let end = MoneyOperationPresentation.date(last, locale: locale)
        guard first != last else { return end }
        let start = MoneyOperationPresentation.date(first, locale: locale, includeYear: first.year != last.year)
        return AppText.string("money.range", start, end)
    }

    private var selectedValue: String {
        guard let point = history.point(on: selectedDay) else { return rangeLabel }
        let date = MoneyOperationPresentation.date(point.day, locale: locale)
        return AppText.string("money.range", date, MoneyAmount.format(point.average, locale: locale))
    }

    private func plot(_ scale: MoneyChartScale) -> some View {
        Canvas { context, size in
            drawChart(in: context, width: size.width, scale: scale)
        }
        .accessibilityHidden(true)
        .frame(height: plotHeight + labelHeight)
        .overlay(alignment: .top) {
            GeometryReader { proxy in
                MoneyPacePlotInput(scroll: { delta in
                    guard proxy.size.width > 0 else { return }
                    moveViewport(to: position + Double(delta / proxy.size.width) * Double(dayCount))
                }, choose: { x in
                    guard proxy.size.width > 0 else { return }
                    let column = Double(x / proxy.size.width) * Double(dayCount)
                    let offset = Int(floor(position - Double(dayCount - 1) + column))
                    select(day(at: min(endOffset, max(startOffset, offset))))
                }, step: { moveSelection(by: $0) })
            }
            .frame(height: plotHeight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppText.string("money.pace.title"))
            .accessibilityValue(selectedValue)
            .accessibilityAdjustableAction { direction in
                endDateEditing()
                switch direction {
                case .increment: moveSelection(by: 1)
                case .decrement: moveSelection(by: -1)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("desktop.money.pace.plot")
            .uiSmokeControl(id: "desktop.money.pace.plot")
        }
    }

    private func drawChart(in context: GraphicsContext, width: CGFloat, scale: MoneyChartScale) {
        // Draw adjacent samples beyond the clip so the line stays continuous while its origin moves.
        let from = day(at: startOffset - 1)
        let through = day(at: endOffset + 1)
        let samples = history.points(from: from, through: through)
        let columnWidth = width / CGFloat(dayCount)
        let origin = position - Double(dayCount - 1)
        let location: (MoneySpendingPace.Point) -> CGPoint = { sample in
            CGPoint(x: (CGFloat(Double(offset(of: sample.day)) - origin) + 0.5) * columnWidth,
                    y: markerRadius + gridHeight * CGFloat(1 - scale.fraction(for: sample.average)))
        }

        var body = context
        body.clip(to: Path(CGRect(x: 0, y: 0, width: width, height: plotHeight)))
        for index in scale.ticks.indices {
            let y = markerRadius + gridHeight * CGFloat(index) / CGFloat(scale.ticks.count - 1)
            body.stroke(segment(from: CGPoint(x: 0, y: y), to: CGPoint(x: width, y: y)), with: .color(stroke))
        }
        let selectedPoint = samples.first(where: { $0.day == selectedDay }).map(location)
        if let point = selectedPoint {
            let guide = segment(from: CGPoint(x: point.x, y: 0), to: CGPoint(x: point.x, y: plotHeight))
            body.stroke(guide, with: .color(accent.opacity(highContrast ? 0.9 : 0.6)), style: StrokeStyle(dash: [3, 4]))
        }
        var line = Path()
        line.addLines(samples.map(location))
        body.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: highContrast ? 3 : 2, lineCap: .round, lineJoin: .round))
        if let point = selectedPoint, (0...width).contains(point.x), width >= markerRadius * 2 {
            // Fractional scrolling can leave the selected center on the lateral clip edge.
            let center = min(width - markerRadius, max(markerRadius, point.x))
            let dot = Path(ellipseIn: CGRect(x: center - markerRadius, y: point.y - markerRadius,
                                            width: markerRadius * 2, height: markerRadius * 2))
            body.fill(dot, with: .color(accent))
        }
        drawDates(samples, in: context, width: width, columnWidth: columnWidth, position: location)
    }

    private func drawDates(_ samples: [MoneySpendingPace.Point], in context: GraphicsContext, width: CGFloat,
                           columnWidth: CGFloat, position location: (MoneySpendingPace.Point) -> CGPoint) {
        let spacing = max(1, Int(ceil(51 / max(1, columnWidth))))
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day()
        let labelSize = CGSize(width: width, height: labelHeight)
        var todayText = context.resolve(Text(AppText.string("money.period.today")).font(.system(size: 10, weight: .semibold)))
        todayText.shading = .color(accent)
        let todayWidth = todayText.measure(in: labelSize).width
        let todayX = samples.last.flatMap { sample -> CGFloat? in
            let x = location(sample).x
            guard sample.day == history.today, x >= 0, x <= width else { return nil }
            return min(width - todayWidth / 2, max(todayWidth / 2, x))
        }
        let ordinaryLimit = todayX.map { $0 - todayWidth / 2 - 4 } ?? width
        var rightEdge: CGFloat = 0
        for sample in samples {
            guard sample.day != history.today, offset(of: sample.day).isMultiple(of: spacing) else { continue }
            let label = sample.day.date(calendar: calendar).formatted(style)
            var text = context.resolve(Text(label).font(.system(size: 10)))
            text.shading = .color(secondary)
            let labelWidth = text.measure(in: labelSize).width
            let center = location(sample).x
            let left = center - labelWidth / 2
            guard left >= rightEdge, center + labelWidth / 2 <= ordinaryLimit else { continue }
            context.draw(text, at: CGPoint(x: center, y: plotHeight + labelHeight / 2))
            rightEdge = center + labelWidth / 2 + 4
        }
        if let todayX {
            context.draw(todayText, at: CGPoint(x: todayX, y: plotHeight + labelHeight / 2))
        }
    }

    private func segment(from: CGPoint, to: CGPoint) -> Path {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
    }

    private func offset(of day: Day) -> Int { day.days(from: history.firstDay, calendar: calendar) }

    private func day(at offset: Int) -> Day {
        MoneyLedger.adjacentDay(history.firstDay, by: min(lastOffset, max(0, offset))) ?? history.today
    }

    private func bounded(_ offset: Double) -> Double {
        max(Double(earliestEndOffset), min(Double(lastOffset), offset))
    }

    private func setPosition(_ offset: Double) {
        let next = bounded(offset)
        let whole = Int(next.rounded())
        partialDay = next - Double(whole)
        visibleEndDay = whole == lastOffset ? nil : day(at: whole)
    }

    private func moveViewport(to offset: Double) {
        let next = bounded(offset)
        let last = Int(next.rounded())
        setPosition(next)
        let selected = self.offset(of: selectedDay)
        if selected < last - dayCount + 1 || selected > last {
            endDateEditing()
            select(day(at: last))
        }
    }

    private func revealIfNeeded(_ day: Day) {
        let index = offset(of: day)
        if index < startOffset { setPosition(Double(index + dayCount - 1)) }
        if index > endOffset { setPosition(Double(index)) }
    }

    private func moveSelection(by amount: Int) {
        let index = offset(of: selectedDay)
        let next = min(lastOffset, max(0, index + amount))
        guard index != next else { return }
        let day = day(at: next)
        revealIfNeeded(day)
        select(day)
    }

    private func jumpToToday() {
        endDateEditing()
        setPosition(Double(lastOffset))
        select(history.today)
    }
}

// A bounded AppKit input area forwards vertical scrolling to the surrounding overview.
struct MoneyPacePlotInput: NSViewRepresentable {
    let scroll: (CGFloat) -> Void
    let choose: (CGFloat) -> Void
    let step: (Int) -> Void

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.focusRingType = .none
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.scroll = scroll
        view.choose = choose
        view.step = step
    }

    final class InputView: NSView {
        var scroll: (CGFloat) -> Void = { _ in }
        var choose: (CGFloat) -> Void = { _ in }
        var step: (Int) -> Void = { _ in }
        private var lastX: CGFloat?
        private var dragging = false

        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard modifiers.isEmpty else {
                super.keyDown(with: event)
                return
            }
            switch event.specialKey {
            case .leftArrow: step(-1)
            case .rightArrow: step(1)
            default: super.keyDown(with: event)
            }
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func scrollWheel(with event: NSEvent) {
            let x = event.scrollingDeltaX
            let y = event.scrollingDeltaY
            let delta = x == 0 && event.modifierFlags.contains(.shift) ? y : x
            guard delta != 0, abs(delta) >= abs(y) else {
                super.scrollWheel(with: event)
                return
            }
            scroll(-delta * (event.hasPreciseScrollingDeltas ? 1 : 12))
        }

        override func mouseDown(with event: NSEvent) {
            lastX = convert(event.locationInWindow, from: nil).x
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let lastX else { return }
            let x = convert(event.locationInWindow, from: nil).x
            guard dragging || abs(x - lastX) >= 4 else { return }
            if !dragging { NSCursor.closedHand.set() }
            dragging = true
            self.lastX = x
            scroll(lastX - x)
        }

        override func mouseUp(with event: NSEvent) {
            defer { cancelPointerGesture() }
            let point = convert(event.locationInWindow, from: nil)
            if lastX != nil, !dragging, bounds.contains(point) {
                // The native responder transition finishes any active date edit before selection.
                window?.makeFirstResponder(self)
                choose(point.x)
            }
        }

        func cancelPointerGesture() {
            lastX = nil
            if dragging { NSCursor.openHand.set() }
            dragging = false
        }
    }
}
