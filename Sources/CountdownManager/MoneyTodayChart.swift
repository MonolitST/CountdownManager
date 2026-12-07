import CountdownCore
import SwiftUI

package struct MoneyTodayBreakdown {
    package static let itemizedOperationLimit = 12

    package struct Segment: Identifiable {
        package let operation: MoneyOperation
        package let start: Double
        package let end: Double

        package var id: UUID { operation.id }

        package func needsSmallMarker(trackWidth: CGFloat, pixelWidth: CGFloat) -> Bool {
            trackWidth >= pixelWidth && frame(trackWidth: trackWidth).width < pixelWidth
        }

        package func frame(trackWidth: CGFloat) -> (width: CGFloat, center: CGFloat) {
            let leading = CGFloat(start) * trackWidth
            let trailing = CGFloat(end) * trackWidth
            return (trailing - leading, (leading + trailing) / 2)
        }
    }

    package struct SmallMarker: Identifiable {
        package let id: Int
        package let center: CGFloat
        package let operations: [UUID]
    }

    package let totals: MoneyTotals
    package let scale: MoneyChartScale
    private let count: Int
    private let expenseCount: Int
    private let segmentsByKind: [MoneyOperation.Kind: [Segment]]

    package var showsSummary: Bool { count > Self.itemizedOperationLimit }

    package init(operations: [MoneyOperation]) {
        let totals = MoneyTotals(operations)
        let scale = MoneyChartScale(maximum: max(totals.expenses, totals.income))
        self.totals = totals
        self.scale = scale
        count = operations.count
        expenseCount = operations.reduce(into: 0) { count, operation in
            if operation.kind == .expense { count += 1 }
        }
        guard operations.count <= Self.itemizedOperationLimit else {
            segmentsByKind = [:]
            return
        }
        segmentsByKind = Dictionary(grouping: operations, by: \.kind).mapValues { lane in
            var cumulative: Int64 = 0
            return lane.map { operation in
                let start = scale.fraction(for: cumulative)
                cumulative += operation.amount
                return Segment(operation: operation, start: start, end: scale.fraction(for: cumulative))
            }
        }
    }

    package func segments(for kind: MoneyOperation.Kind) -> [Segment] {
        segmentsByKind[kind] ?? []
    }

    package func count(for kind: MoneyOperation.Kind) -> Int {
        kind == .expense ? expenseCount : count - expenseCount
    }

    package func summaryBarWidth(for kind: MoneyOperation.Kind, trackWidth: CGFloat, pixelWidth: CGFloat) -> CGFloat {
        let total = kind == .expense ? totals.expenses : totals.income
        guard total > 0, trackWidth > 0 else { return 0 }
        let proportionalWidth = CGFloat(scale.fraction(for: total)) * trackWidth
        return min(trackWidth, max(pixelWidth, proportionalWidth))
    }

    package static func smallMarkers(
        for segments: [Segment], trackWidth: CGFloat, pixelWidth: CGFloat
    ) -> [SmallMarker] {
        guard pixelWidth > 0, trackWidth >= pixelWidth else { return [] }
        let lastPixel = Int(trackWidth / pixelWidth) - 1
        var grouped: [Int: [UUID]] = [:]
        for segment in segments where segment.needsSmallMarker(trackWidth: trackWidth, pixelWidth: pixelWidth) {
            // Only markers snap to the pixel grid. Regular segments keep their original boundaries.
            let position = segment.frame(trackWidth: trackWidth).center
            let pixel = min(lastPixel, Int(position / pixelWidth))
            grouped[pixel, default: []].append(segment.id)
        }
        return grouped.keys.sorted().map { pixel in
            SmallMarker(id: pixel, center: (CGFloat(pixel) + 0.5) * pixelWidth, operations: grouped[pixel, default: []])
        }
    }
}

struct MoneyTodayChart: View {
    @Environment(\.countdownPalette) private var palette
    let operations: [MoneyOperation]
    let selectToday: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @FocusState private var focusedAmount: UUID?
    @State private var selectedOperation: UUID?
    @State private var hoveredOperation: HoverTarget?
    @State private var trackWidth: CGFloat = 0

    private let smokeID = "desktop.money.today.chart"
    private let trackHeight: CGFloat = 22

    private enum HoverTarget: Equatable {
        case amount(UUID), segment(UUID)

        var operationID: UUID {
            switch self {
            case let .amount(id), let .segment(id): id
            }
        }
    }

    private var pixelWidth: CGFloat { 1 / max(1, displayScale) }
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var activeOperation: UUID? { hoveredOperation?.operationID ?? focusedAmount ?? selectedOperation }
    private var surface: Color {
        palette.surface(for: colorScheme, elevated: false, highContrast: highContrast)
    }
    private var stroke: Color { palette.stroke(for: colorScheme, highContrast: highContrast) }
    private var secondary: Color { palette.secondaryInk(for: colorScheme) }

    var body: some View {
        let breakdown = MoneyTodayBreakdown(operations: operations)
        VStack(alignment: .leading, spacing: 11) {
            Text(AppText.string("money.chart.todayTitle"))
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if operations.isEmpty {
                Text(AppText.string("money.emptyToday"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .accessibilityIdentifier(smokeID + ".empty")
                    .uiSmokeControl(id: smokeID + ".spent", value: { signed(0, kind: .expense) })
                    .uiSmokeControl(id: smokeID + ".received", value: { signed(0, kind: .income) })
            } else {
                Text(AppText.string("money.chart.todayScale"))
                    .font(.caption)
                    .foregroundStyle(secondary)
                lane(.expense, total: breakdown.totals.expenses, breakdown: breakdown)
                lane(.income, total: breakdown.totals.income, breakdown: breakdown)
                axis(breakdown.scale)
                if !breakdown.showsSummary && MoneyOperation.Kind.allCases.contains(where: { kind in
                    breakdown.segments(for: kind).contains { $0.needsSmallMarker(trackWidth: trackWidth, pixelWidth: pixelWidth) }
                }) {
                    Text(AppText.string("money.chart.todaySmallMarkers"))
                        .font(.caption)
                        .foregroundStyle(secondary)
                        .accessibilityIdentifier(smokeID + ".small-markers")
                        .uiSmokeControl(id: smokeID + ".small-markers")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: MoneyTodayWidthKey.self, value: proxy.size.width)
            }
            .allowsHitTesting(false)
        }
        .onPreferenceChange(MoneyTodayWidthKey.self) { trackWidth = $0 }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(stroke)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(smokeID)
        .uiSmokeControl(id: smokeID, value: { operations.isEmpty ? "empty" : breakdown.showsSummary ? "summary" : "plotted" })
        .uiSmokeControl(id: smokeID + ".selection", value: { selectedOperation?.uuidString ?? "" })
        .uiSmokeControl(id: smokeID + ".highlight", value: { activeOperation?.uuidString ?? "" })
        .onExitCommand(perform: focusedAmount != nil && selectedOperation != nil ? clearSelection : nil)
        .onChange(of: focusedAmount) { focused in
            if focused != nil { hoveredOperation = nil }
        }
        .onChange(of: operations) { updated in
            if updated.count > MoneyTodayBreakdown.itemizedOperationLimit {
                selectedOperation = nil
                hoveredOperation = nil
                focusedAmount = nil
                return
            }
            let ids = Set(updated.map(\.id))
            if let selectedOperation, !ids.contains(selectedOperation) { self.selectedOperation = nil }
            if let hoveredOperation, !ids.contains(hoveredOperation.operationID) { self.hoveredOperation = nil }
            if let focusedAmount, !ids.contains(focusedAmount) { self.focusedAmount = nil }
        }
    }

    private func lane(_ kind: MoneyOperation.Kind, total: Int64, breakdown: MoneyTodayBreakdown) -> some View {
        let segments = breakdown.segments(for: kind)
        let id = smokeID + (kind == .expense ? ".spent" : ".received")
        let count = MoneyOperationPresentation.countLabel(breakdown.count(for: kind), locale: locale)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(AppText.string(kind == .expense ? "money.spent" : "money.received"))
                    .accessibilityAddTraits(.isHeader)
                if breakdown.showsSummary {
                    Text(count)
                        .font(.caption)
                        .foregroundStyle(secondary)
                        .accessibilityIdentifier(id + ".count")
                        .uiSmokeControl(id: id + ".count", value: { count })
                }
                Spacer(minLength: 4)
                Text(signed(total, kind: kind))
                    .monospacedDigit()
                    .foregroundStyle(total > 0 ? ink(kind) : palette.ink(for: colorScheme))
                    .accessibilityIdentifier(id)
                    .uiSmokeControl(id: id, value: { signed(total, kind: kind) })
            }
            .font(.system(size: 12, weight: .semibold))
            track(kind, breakdown: breakdown)
                .uiSmokeControl(id: smokeID + (kind == .expense ? ".lane.spent" : ".lane.received"))
            if !segments.isEmpty {
                MoneyTodayAmountFlow {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        amountControl(segment.operation, index: index)
                    }
                }
            }
        }
    }

    private func track(_ kind: MoneyOperation.Kind, breakdown: MoneyTodayBreakdown) -> some View {
        let tickCount = breakdown.scale.ticks.count
        let color = ink(kind)
        let segments = breakdown.segments(for: kind)
        return GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                palette.surface(for: colorScheme, elevated: true, highContrast: highContrast)
                    .allowsHitTesting(false)
                if tickCount > 1 {
                    ForEach(0..<tickCount, id: \.self) { tick in
                        let center = CGFloat(tick) * width / CGFloat(tickCount - 1)
                        Rectangle()
                            .fill(stroke)
                            .frame(width: pixelWidth, height: trackHeight)
                            .position(x: center, y: trackHeight / 2)
                            .allowsHitTesting(false)
                    }
                }
                if breakdown.showsSummary {
                    Rectangle().fill(color)
                        .frame(width: breakdown.summaryBarWidth(for: kind, trackWidth: width, pixelWidth: pixelWidth),
                               height: trackHeight)
                        .allowsHitTesting(false)
                } else {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        let frame = segment.frame(trackWidth: width)
                        if frame.width >= pixelWidth {
                            segmentButton(segment.operation, color: color, index: index, width: frame.width)
                                .position(x: frame.center, y: trackHeight / 2)
                        }
                    }
                    ForEach(MoneyTodayBreakdown.smallMarkers(for: segments, trackWidth: width, pixelWidth: pixelWidth)) { marker in
                        let isActive = activeOperation.map { marker.operations.contains($0) } ?? false
                        Rectangle()
                            .fill(palette.ink(for: colorScheme).opacity(isActive || highContrast ? 1 : 0.76))
                            .frame(width: pixelWidth, height: trackHeight)
                            .position(x: marker.center, y: trackHeight / 2)
                            .allowsHitTesting(false)
                            .zIndex(1)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .frame(height: trackHeight)
        .accessibilityHidden(true)
    }

    private func segmentButton(_ operation: MoneyOperation, color: Color, index: Int, width: CGFloat) -> some View {
        let id = smokeID + ".segment." + operation.id.uuidString
        return Button {
            select(operation.id)
        } label: {
            Rectangle()
                .fill(color.opacity(markOpacity(for: operation.id, index: index)))
                .overlay(alignment: .trailing) {
                    if width > 3 * pixelWidth {
                        Rectangle().fill(surface)
                            .frame(width: pixelWidth)
                    }
                }
                .frame(width: width, height: trackHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(operationHelp(operation))
        .accessibilityIdentifier(id)
        .onHover { trackHover(.segment(operation.id), active: $0) }
        .uiSmokeControl(id: id, action: { select(operation.id) }, value: { signedOperation(operation) })
    }

    private func amountControl(_ operation: MoneyOperation, index: Int) -> some View {
        let id = smokeID + ".operation." + operation.id.uuidString
        let color = ink(operation.kind)
        let isActive = activeOperation == operation.id
        let isFocused = focusedAmount == operation.id
        let fillOpacity = palette.opacity(
            isFocused ? "money.today_chart.focus_fill_opacity" : "money.today_chart.hover_fill_opacity",
            for: colorScheme, highContrast: highContrast,
            fallback: isFocused ? (highContrast ? 0.34 : 0.25) : (highContrast ? 0.22 : 0.13)
        )
        return Button {
            select(operation.id)
        } label: {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(markOpacity(for: operation.id, index: index)))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                if !operation.note.isEmpty {
                    Text(operation.note)
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 117, alignment: .leading)
                }
                Text(signedOperation(operation))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.system(size: 11))
            .padding(.horizontal, 7)
            .frame(minHeight: 23)
            .background(isActive || isFocused ? color.opacity(fillOpacity) : .clear,
                        in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardFocusableAction {
            hoveredOperation = nil
            select(operation.id)
        }
        .focused($focusedAmount, equals: operation.id)
        .help(operationHelp(operation))
        .accessibilityLabel(MoneyOperationPresentation.title(operation))
        .accessibilityValue(signedOperation(operation))
        .accessibilityAddTraits(selectedOperation == operation.id ? .isSelected : [])
        .accessibilityIdentifier(id)
        .onHover { trackHover(.amount(operation.id), active: $0) }
        .uiSmokeControl(id: id, action: { select(operation.id) }, value: { signedOperation(operation) })
        .uiSmokeControl(id: smokeID + ".focus." + operation.id.uuidString, action: { focusedAmount = operation.id },
                        value: { focusedAmount == operation.id ? "focused" : "" })
    }

    private func axis(_ scale: MoneyChartScale) -> some View {
        let ticks = scale.ticks.reversed().map { Int64($0) }
        let labels = ticks.map { MoneyAmount.format($0, locale: locale) }
        return ViewThatFits(in: .horizontal) {
            axisLabels(labels)
            axisLabels([labels.first ?? "", labels.last ?? ""])
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(secondary)
        .uiSmokeControl(id: smokeID + ".scale", value: { labels.last ?? "" })
    }

    private func axisLabels(_ labels: [String]) -> some View {
        MoneyTodayTicksLayout {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(label).fixedSize()
            }
        }
    }

    private func select(_ id: UUID) {
        selectedOperation = selectedOperation == id ? nil : id
        selectToday()
    }

    private func clearSelection() {
        selectedOperation = nil
    }

    private func trackHover(_ target: HoverTarget, active: Bool) {
        if active { hoveredOperation = target } else if hoveredOperation == target { hoveredOperation = nil }
    }

    private func markOpacity(for id: UUID, index: Int) -> Double {
        if activeOperation == id { return 1 }
        if activeOperation != nil && !highContrast { return 0.5 }
        return index.isMultiple(of: 2) ? 0.92 : 0.72
    }

    private func ink(_ kind: MoneyOperation.Kind) -> Color {
        if kind == .expense {
            return palette.color("money.today_chart.expense", for: colorScheme, highContrast: highContrast,
                                 fallback: palette.accentInk(for: colorScheme, highContrast: highContrast))
        }
        return palette.color("money.today_chart.income", for: colorScheme, highContrast: highContrast,
                             fallback: palette.incomeInk(for: colorScheme, highContrast: highContrast))
    }

    private func signed(_ cents: Int64, kind: MoneyOperation.Kind) -> String {
        let sign = cents > 0 && kind == .income ? "+" : ""
        return sign + MoneyAmount.format(kind == .expense ? -cents : cents, locale: locale)
    }

    private func signedOperation(_ operation: MoneyOperation) -> String {
        MoneyOperationPresentation.signedAmount(operation, locale: locale)
    }

    private func operationHelp(_ operation: MoneyOperation) -> String {
        let amount = signedOperation(operation)
        let name = MoneyOperationPresentation.title(operation)
        return "\(name) · \(amount)"
    }
}

private struct MoneyTodayWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct MoneyTodayTicksLayout: Layout {
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let minimumWidth = minimumWidth(for: sizes)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimumWidth
        return CGSize(width: max(width, minimumWidth), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() {
            let fraction = CGFloat(index) / CGFloat(max(1, subviews.count - 1))
            let anchor = index == 0 ? UnitPoint.topLeading :
                index == subviews.count - 1 ? .topTrailing : .top
            subview.place(at: CGPoint(x: bounds.minX + fraction * bounds.width, y: bounds.minY),
                          anchor: anchor, proposal: .unspecified)
        }
    }

    private func minimumWidth(for sizes: [CGSize]) -> CGFloat {
        let gaps = zip(sizes.indices.dropLast(), sizes.indices.dropFirst()).map { left, right in
            let leftWidth = left == 0 ? sizes[left].width : sizes[left].width / 2
            let rightWidth = right == sizes.count - 1 ? sizes[right].width : sizes[right].width / 2
            return leftWidth + spacing + rightWidth
        }
        return (gaps.max() ?? 0) * CGFloat(gaps.count)
    }
}

private struct MoneyTodayAmountFlow: Layout {
    private let spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        return subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            return frame
        }
    }
}
