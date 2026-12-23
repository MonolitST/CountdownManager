import AppKit
import CountdownCore
import SwiftUI

struct MoneySpendingTiles: View {
    static let scrollSpace = "money-overview"
    static let cardInset: CGFloat = 14
    static let smallerAmountsRowHeight: CGFloat = 28
    private static let tileGap: CGFloat = 2

    enum Scope: Hashable {
        case months
        case days(MoneyMonth?)
        case operations(Day)
        case names(String)
    }

    struct Entry: Identifiable, Equatable {
        enum Subject: Equatable {
            case bucket(MoneyChartPoint.Bucket)
            case group(MoneyNameGroup)
        }

        enum ID: Hashable {
            case bucket(MoneyChartPoint.Bucket, MoneyOperation.Kind)
            case group(MoneyNameGroup.ID)
        }

        let subject: Subject
        let kind: MoneyOperation.Kind
        let title: String
        let shortTitle: String
        let amount: Int64

        var id: ID {
            switch subject {
            case let .bucket(bucket): return .bucket(bucket, kind)
            case let .group(group): return .group(group.id)
            }
        }

        // Keep the accessibility identifier opaque even when the name contains personal data.
        // The group itself is always identified by its kind and normalized name.
        var controlID: String {
            switch subject {
            case let .bucket(bucket):
                return Self.periodID(bucket) + (kind == .income ? ".income" : "")
            case let .group(group):
                return "desktop.money.spending.operation." + group.operations[0].id.uuidString
            }
        }

        static func periodID(_ bucket: MoneyChartPoint.Bucket) -> String {
            switch bucket {
            case let .month(month):
                return "desktop.money.spending.month." + String(format: "%04d-%02d", month.year, month.month)
            case let .day(day):
                return "desktop.money.spending.day." + String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
            }
        }

        var bucket: MoneyChartPoint.Bucket? {
            if case let .bucket(bucket) = subject { return bucket }
            return nil
        }
    }

    let scope: Scope
    let entries: [Entry]
    let currentDay: Day
    let select: (MoneyChartPoint.Bucket) -> Void
    let back: () -> Void
    let canGoBack: Bool
    let allowsGroupSelection: Bool
    let selectedGroup: MoneyNameGroup.ID?
    let selectGroup: (MoneyNameGroup.ID) -> Void

    @Environment(\.countdownPalette) private var palette
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @State private var width: CGFloat = 0
    @State private var showsSmallAmounts = false
    @State private var smallAmountsHeight: CGFloat = 0
    @State private var disclosureHeight: CGFloat = 0
    @State private var focusNavigation: FocusNavigation?
    @State private var keyboardFocus: FocusTarget?
    @State private var hovered: HoverTarget?
    @State private var canvasPointer = CanvasPointer()
    @State private var placementCache = PlacementCache()
    @FocusState private var focus: FocusTarget?

    private enum FocusTarget: Hashable {
        case back
        case period(MoneyChartPoint.Bucket)
        case entry(Entry.ID, disclosure: Bool)
        case smallerAmounts
    }

    private enum FocusNavigation: Equatable {
        case drillDown
        case goBack
    }

    private enum HoverTarget: Equatable {
        case canvasOperation(Entry.ID)
        case canvasPeriod(MoneyChartPoint.Bucket)
        case amount(Entry.ID)
        case disclosurePeriod(MoneyChartPoint.Bucket)

        func matches(_ tile: PlacedEntry) -> Bool {
            switch self {
            case let .canvasOperation(id), let .amount(id): return tile.id == id
            case let .canvasPeriod(bucket), let .disclosurePeriod(bucket): return tile.entry.bucket == bucket
            }
        }

        var isOnCanvas: Bool {
            switch self {
            case .canvasOperation, .canvasPeriod: return true
            case .amount, .disclosurePeriod: return false
            }
        }
    }

    private final class CanvasPointer {
        private var frame = CGRect.zero
        // Keep the last window-local position without updating SwiftUI for each mouse movement.
        private var position: CGPoint?

        func move(to location: CGPoint) -> CGPoint? {
            position = CGPoint(x: location.x + frame.minX, y: location.y + frame.minY)
            return canvasLocation
        }

        func updateFrame(_ frame: CGRect) -> CGPoint? {
            self.frame = frame
            if canvasLocation == nil { clear() }
            return canvasLocation
        }

        private var canvasLocation: CGPoint? {
            guard let position, frame.contains(position) else { return nil }
            return CGPoint(x: position.x - frame.minX, y: position.y - frame.minY)
        }

        func clear() {
            position = nil
        }
    }

    private struct PlacedEntry: Identifiable {
        let entry: Entry
        let frame: CGRect
        let toneIndex: Int
        let amount: String
        let showsAmount: Bool
        let periodFrame: CGRect?
        let periodTitle: String?
        var groupDetail = ""
        var visibleDetail = ""
        var titleFits = true

        var needsDisclosure: Bool { !showsAmount || !titleFits || visibleDetail != groupDetail }

        var id: Entry.ID { entry.id }
        var targetFrame: CGRect { periodFrame ?? frame }
        var hasClickTarget: Bool { MoneySpendingTiles.canActivate(targetFrame) }

        var paintedFrame: CGRect {
            if periodFrame != nil { return frame }
            let edge = MoneySpendingTiles.tileGap / 2
            return hasClickTarget ? frame.insetBy(dx: edge, dy: edge) : frame
        }
    }

    private struct PlacedPeriod: Identifiable {
        let id: MoneyChartPoint.Bucket
        let title: String
        let frame: CGRect
        let tiles: [PlacedEntry]

        var controlID: String { Entry.periodID(id) + ".group" }
        var hasClickTarget: Bool { MoneySpendingTiles.canActivate(frame) }
        var visibleTitle: String? { tiles.compactMap(\.periodTitle).first }
        var showFullDisclosure: Bool { !hasClickTarget || visibleTitle == nil }
        var disclosedTiles: [PlacedEntry] { showFullDisclosure ? tiles : tiles.filter { !$0.showsAmount } }
    }

    private enum DisclosureRow: Identifiable {
        case amount(PlacedEntry)
        case period(PlacedPeriod)

        enum ID: Hashable {
            case amount(Entry.ID)
            case period(MoneyChartPoint.Bucket)
        }

        var id: ID {
            switch self {
            case let .amount(tile): return .amount(tile.id)
            case let .period(period): return .period(period.id)
            }
        }
    }

    private struct Placement {
        let periods: [PlacedPeriod]
        let operations: [PlacedEntry]

        var smallerAmounts: [PlacedEntry] {
            periods.flatMap(\.disclosedTiles) + operations.filter(\.needsDisclosure)
        }

        var disclosureRows: [DisclosureRow] {
            let periodRows = periods.flatMap { period -> [DisclosureRow] in
                let disclosed = period.disclosedTiles
                if !period.hasClickTarget || disclosed.count > 1 { return [.period(period)] }
                return disclosed.map(DisclosureRow.amount)
            }
            return periodRows + operations.filter(\.needsDisclosure).map(DisclosureRow.amount)
        }
    }

    private struct PlacementInput: Equatable {
        let entries: [Entry]
        let size: CGSize
        let locale: Locale
        let showsPercentages: Bool

        func signedAmount(_ entry: Entry) -> String {
            if entry.kind == .income { return "+" + MoneyAmount.format(entry.amount, locale: locale) }
            return MoneyAmount.format(-entry.amount, locale: locale)
        }
    }

    private final class PlacementCache {
        // Keep only the current layout. Hover and keyboard state never invalidate it.
        private var snapshot: (input: PlacementInput, placement: Placement)?

        func placement(for input: PlacementInput, create: () -> Placement) -> Placement {
            if let snapshot, snapshot.input == input { return snapshot.placement }
            let placement = create()
            snapshot = (input, placement)
            return placement
        }
    }

    private let mapHeight: CGFloat = 244
    private let containerID = "desktop.money.spending.tiles"
    private let backID = "desktop.money.spending.back"
    private let smallerAmountsID = "desktop.money.spending.small"
    private let tileCornerRadius: CGFloat = 6
    private let tileInset: CGFloat = 7
    private let amountFontSize: CGFloat = 11
    private var highContrast: Bool { accessibilitySettings.prefersHighContrast }
    private var ink: Color { palette.spendingTileInk(for: colorScheme, highContrast: highContrast) }
    private var secondary: Color { palette.secondaryInk(for: colorScheme) }

    private static func canActivate(_ frame: CGRect) -> Bool {
        frame.width >= 32 && frame.height >= 28
    }

    private func isLinked(_ tile: PlacedEntry) -> Bool {
        guard showsSmallAmounts && isEnabled else { return false }
        if let hovered { return hovered.matches(tile) }
        switch keyboardFocus {
        case let .entry(id, _): return tile.id == id
        case let .period(bucket): return tile.entry.bucket == bucket
        default: return false
        }
    }

    private var showsPeriodGroups: Bool {
        if case .names = scope { return true }
        return false
    }

    private var heading: String {
        switch scope {
        case .months: return AppText.string("money.spending.byMonth")
        case .days: return AppText.string("money.spending.byDay")
        case .operations: return AppText.string("money.spending.byOperation")
        case let .names(range): return range
        }
    }

    private var detail: String? {
        switch scope {
        case .months, .days(nil), .names: return nil
        case let .days(month?): return MoneyOperationPresentation.month(month, locale: locale)
        case let .operations(day): return MoneyOperationPresentation.date(day, locale: locale)
        }
    }

    private var backTitle: String {
        if case .operations = scope { return AppText.string("money.spending.backToDays") }
        return AppText.string("money.backToMonths")
    }

    private var disclosureScope: Scope? {
        if case .operations = scope { return nil }
        return scope
    }

    private var emptyMessageText: String {
        AppText.string("money.chart.empty")
    }

    private var emptyMessage: some View {
        Text(emptyMessageText)
            .font(.caption)
            .foregroundStyle(secondary)
            .accessibilityIdentifier("desktop.money.spending.empty")
            .uiSmokeControl(id: "desktop.money.spending.empty")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            legend
            map
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Self.cardInset)
        .background(palette.surface(for: colorScheme, elevated: false, highContrast: highContrast),
                    in: RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AuroraInstrument.cardCornerRadius)
                .strokeBorder(palette.stroke(for: colorScheme, highContrast: highContrast))
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(containerID)
        .uiSmokeControl(id: containerID)
        .onChange(of: disclosureScope) { _ in
            showsSmallAmounts = false
            smallAmountsHeight = 0
        }
        .onChange(of: scope) { _ in resetHover() }
        .onChange(of: entries) { _ in resetHover() }
        .onChange(of: locale) { _ in resetHover() }
        .onChange(of: isEnabled) { enabled in
            if !enabled { resetHover() }
        }
        .onDisappear(perform: resetHover)
        .onChange(of: focus) { target in
            if DeletionConfirmationFocus.keyboardEventIsCurrent {
                keyboardFocus = target
                if target != nil { resetHover() }
            } else if target != keyboardFocus {
                keyboardFocus = nil
            }
        }
        .task(id: scope) {
            guard let navigation = focusNavigation else { return }
            // Let the disappearing button release focus before assigning the new target.
            await Task.yield()
            guard !Task.isCancelled, focusNavigation == navigation else { return }
            focusNavigation = nil
            let target = focusTarget(after: navigation)
            keyboardFocus = target
            focus = target
        }
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                legendKeys
                Text(AppText.string("money.spending.relativeArea")).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                legendKeys
                Text(AppText.string("money.spending.relativeArea"))
            }
        }
        .font(.caption)
        .foregroundStyle(secondary)
    }

    private var legendKeys: some View {
        HStack(spacing: 12) {
            legendKey("money.history.expenses", tone: .terracotta)
            legendKey("money.history.income", tone: .sage)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func legendKey(_ key: String, tone: MoneySpendingTileTone) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2)
                .fill(palette.spendingTileFill(tone, for: colorScheme, highContrast: highContrast))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(AppText.string(key))
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(heading)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(secondary)
                        .accessibilityIdentifier("desktop.money.spending.date")
                        .uiSmokeControl(id: "desktop.money.spending.date", value: { detail })
                }
            }
            Spacer(minLength: 0)
            if canGoBack {
                Button(action: { goBack(fromKeyboard: DeletionConfirmationFocus.keyboardEventIsCurrent) }) {
                    Label(backTitle, systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .keyboardFocusableAction(focused: keyboardFocus == .back) { goBack(fromKeyboard: true) }
                .focused($focus, equals: .back)
                .accessibilityIdentifier(backID)
                .uiSmokeControl(id: backID, action: back)
            }
        }
    }

    private func goBack(fromKeyboard: Bool) {
        keyboardFocus = fromKeyboard ? .back : nil
        focusNavigation = fromKeyboard ? .goBack : nil
        back()
    }

    private func focusTarget(after navigation: FocusNavigation) -> FocusTarget? {
        if navigation == .goBack {
            let preferred: MoneyChartPoint.Bucket = scope == .months ? .month(MoneyMonth(currentDay)) : .day(currentDay)
            let visible = placement(at: width).periods.filter(\.hasClickTarget)
            if let period = visible.first(where: { $0.id == preferred }) ?? visible.first {
                return .period(period.id)
            }
        }
        return canGoBack ? .back : nil
    }

    private func placement(at width: CGFloat) -> Placement {
        let input = PlacementInput(entries: entries, size: CGSize(width: width, height: mapHeight),
                                   locale: locale, showsPercentages: showsPeriodGroups)
        return placementCache.placement(for: input) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: amountFontSize, weight: .regular)
            let weights = input.entries.map { (amount: $0.amount, kind: $0.kind, bucket: $0.bucket) }
            let tiles = MoneySpendingTreemap.mosaicTiles(entries: weights, size: input.size)
            let groups = Dictionary(grouping: tiles) { input.entries[$0.index].bucket }
            let operations = (groups[nil] ?? []).map { placedGroup($0, input: input, amountFont: font) }
            var seen = Set<MoneyChartPoint.Bucket>()
            let periods = tiles.compactMap { tile -> PlacedPeriod? in
                let entry = input.entries[tile.index]
                guard let bucket = entry.bucket, seen.insert(bucket).inserted, let parts = groups[bucket] else { return nil }
                return placedPeriod(bucket, title: entry.title, parts: parts, input: input, amountFont: font)
            }
            return Placement(periods: periods, operations: operations)
        }
    }

    private func placedGroup(_ tile: MoneySpendingTreemap.Tile, input: PlacementInput, amountFont: NSFont) -> PlacedEntry {
        let entry = input.entries[tile.index]
        let frame = tile.frame
        let amount = input.signedAmount(entry)
        let fits = frame.width >= 58 && frame.height >= 48 && textFits(amount, in: frame, font: amountFont)
        var placed = PlacedEntry(entry: entry, frame: frame, toneIndex: tile.toneIndex,
                                 amount: amount, showsAmount: fits, periodFrame: nil, periodTitle: nil)
        guard case let .group(group) = entry.subject else { return placed }
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        placed.titleFits = textFits(entry.title, in: frame, font: titleFont)
        let count = group.operations.count
        let countLabel = count > 1 ? MoneyOperationPresentation.countLabel(count, locale: input.locale) : nil
        let share = input.showsPercentages ? group.percentage(locale: input.locale) : nil
        placed.groupDetail = [countLabel, share].compactMap { $0 }.joined(separator: " · ")
        if fits && frame.height >= 64 {
            if textFits(placed.groupDetail, in: frame, font: amountFont) {
                placed.visibleDetail = placed.groupDetail
            } else if let share, textFits(share, in: frame, font: amountFont) {
                placed.visibleDetail = share
            }
        }
        return placed
    }

    private func placedPeriod(
        _ bucket: MoneyChartPoint.Bucket, title: String, parts: [MoneySpendingTreemap.Tile], input: PlacementInput, amountFont: NSFont
    ) -> PlacedPeriod {
        let frame = parts.reduce(CGRect.null) { $0.union($1.frame) }
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        var placedTitle = false
        let tiles = parts.map { part in
            let entry = input.entries[part.index]
            let amount = input.signedAmount(entry)
            let visibleTitle = placedTitle ? nil : periodTitle(entry, in: part.frame, font: font)
            placedTitle = placedTitle || visibleTitle != nil
            let fits = part.frame.height >= (visibleTitle == nil ? 29 : 46) && textFits(amount, in: part.frame, font: amountFont)
            return PlacedEntry(entry: entry, frame: part.frame, toneIndex: part.toneIndex,
                               amount: amount, showsAmount: fits, periodFrame: frame, periodTitle: visibleTitle)
        }
        return PlacedPeriod(id: bucket, title: title, frame: frame, tiles: tiles)
    }

    private func periodTitle(_ entry: Entry, in frame: CGRect, font: NSFont) -> String? {
        guard frame.height >= 25 else { return nil }
        if textFits(entry.title, in: frame, font: font) { return entry.title }
        if textFits(entry.shortTitle, in: frame, font: font) { return entry.shortTitle }
        if case let .day(day)? = entry.bucket {
            let number = day.day.formatted(.number.locale(locale))
            if textFits(number, in: frame, font: font) { return number }
        }
        return nil
    }

    private func textFits(_ text: String, in frame: CGRect, font: NSFont) -> Bool {
        let available = frame.width - Self.tileGap - tileInset * 2
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1 <= available
    }

    private var map: some View {
        let placed = placement(at: width)
        let smallEntries = placed.smallerAmounts
        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if entries.isEmpty { emptyMessage }
                ForEach(placed.periods) { period in
                    periodView(period)
                        .frame(width: period.frame.width, height: period.frame.height)
                        .position(x: period.frame.midX, y: period.frame.midY)
                }
                ForEach(placed.operations) { tile in
                    Group {
                        if tile.hasClickTarget {
                            entryView(tile) { tileLabel(tile) }
                        } else {
                            tileBackground(tile)
                                .accessibilityHidden(true)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: tile.frame.width, height: tile.frame.height)
                    .position(x: tile.frame.midX, y: tile.frame.midY)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: mapHeight, alignment: .topLeading)
            .uiSmokeControl(id: containerID + ".canvas")
            .contentShape(Rectangle())
            .background {
                if showsSmallAmounts && isEnabled {
                    MoneyHoverArea { trackCanvasHover($0, placement: placed) }
                }
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: updateCanvasFrame)
            smallerAmounts(placed.disclosureRows)
        }
        .uiSmokeControl(id: containerID + ".highlight", value: {
            smallEntries.filter(isLinked).map { $0.entry.controlID }.sorted().joined(separator: "|")
        })
    }

    private func updateCanvasFrame(_ frame: CGRect) {
        if width != frame.width { width = frame.width }
        if let location = canvasPointer.updateFrame(frame), showsSmallAmounts && isEnabled {
            updateCanvasHover(at: location, placement: placement(at: frame.width))
        } else {
            clearCanvasHover()
        }
    }

    private func trackCanvasHover(_ phase: HoverPhase, placement: Placement) {
        guard showsSmallAmounts && isEnabled else { return }
        switch phase {
        case let .active(position):
            if let location = canvasPointer.move(to: position) {
                updateCanvasHover(at: location, placement: placement)
            } else {
                clearCanvasHover()
            }
        case .ended:
            canvasPointer.clear()
            clearCanvasHover()
        }
    }

    private func updateCanvasHover(at location: CGPoint, placement: Placement) {
        // A date has one painted shape even when only one of its amounts needs disclosure.
        let period = placement.periods.first {
            $0.frame.contains(location) && !$0.disclosedTiles.isEmpty
                && periodShape(for: $0.frame).path(in: $0.frame).contains(location)
        }
        let target = period.map { HoverTarget.canvasPeriod($0.id) } ?? placement.operations.first { tile in
            tile.needsDisclosure && tile.paintedFrame.contains(location)
                && tileShape.path(in: tile.paintedFrame).contains(location)
        }.map { HoverTarget.canvasOperation($0.id) }
        if target != hovered && (target != nil || hovered?.isOnCanvas == true) { hovered = target }
    }

    private func clearCanvasHover() {
        if hovered?.isOnCanvas == true { hovered = nil }
    }

    private func trackDisclosureHover(_ target: HoverTarget, phase: HoverPhase) {
        guard showsSmallAmounts && isEnabled else { return }
        switch phase {
        case .active:
            canvasPointer.clear()
            if hovered != target { hovered = target }
        case .ended:
            clearDisclosureHover(target)
        }
    }

    private func clearDisclosureHover(_ target: HoverTarget) {
        if hovered == target { hovered = nil }
    }

    private func resetHover() {
        canvasPointer.clear()
        hovered = nil
    }

    private func smallerAmounts(_ rows: [DisclosureRow]) -> some View {
        let visible = showsSmallAmounts || !rows.isEmpty
        let title = AppText.string("money.spending.smallTiles")
        let toggle = { showsSmallAmounts.toggle() }
        return VStack(alignment: .leading, spacing: 4) {
            Button(action: toggle) {
                smallAmountsLabel(title, symbol: showsSmallAmounts ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.plain)
            .keyboardFocusableAction(when: visible, focused: keyboardFocus == .smallerAmounts, activate: toggle)
            .focused($focus, equals: .smallerAmounts)
            .accessibilityLabel(title)
            .accessibilityValue(AppText.string(showsSmallAmounts ? "icon.expanded" : "icon.collapsed"))
            .accessibilityIdentifier(smallerAmountsID)
            .uiSmokeControl(id: smallerAmountsID, value: { showsSmallAmounts ? "expanded" : "collapsed" })

            if showsSmallAmounts {
                if rows.isEmpty {
                    Text(AppText.string("money.spending.noSmallTiles"))
                        .font(.caption)
                        .foregroundStyle(secondary)
                } else {
                    smallAmountRows(rows)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
            disclosureHeight = height
            if showsSmallAmounts { smallAmountsHeight = max(smallAmountsHeight, height) }
        }
        .onChange(of: showsSmallAmounts) { expanded in
            if !expanded {
                smallAmountsHeight = 0
                resetHover()
            }
        }
        // Keep the scroll document's trailing space until the user closes the disclosure.
        .frame(minHeight: showsSmallAmounts ? smallAmountsHeight : nil, alignment: .top)
        .overlay(alignment: .topLeading) {
            if showsSmallAmounts && smallAmountsHeight > disclosureHeight {
                disclosureRecovery
            }
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .disabled(!visible)
    }

    private func smallAmountsLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .frame(width: 11)
                .accessibilityHidden(true)
            Text(title)
        }
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: Self.smallerAmountsRowHeight, alignment: .leading)
        .contentShape(.interaction, Rectangle())
    }

    private var disclosureRecovery: some View {
        GeometryReader { geometry in
            let hiddenHeight = -geometry.frame(in: .named(Self.scrollSpace)).minY
            if hiddenHeight >= disclosureHeight {
                let collapse = { showsSmallAmounts = false }
                let id = smallerAmountsID + ".collapse"
                VStack(alignment: .leading, spacing: 8) {
                    if entries.isEmpty {
                        Text(emptyMessageText)
                            .font(.caption)
                            .foregroundStyle(secondary)
                    }
                    Button(action: collapse) {
                        smallAmountsLabel(AppText.string("money.spending.collapseSmallTiles"), symbol: "chevron.up")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(id)
                    .uiSmokeControl(id: id)
                }
                .offset(y: hiddenHeight + 10)
            }
        }
    }

    private func smallAmountRows(_ rows: [DisclosureRow]) -> some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(rows) { row in
                switch row {
                case let .amount(tile):
                    let target = HoverTarget.amount(tile.id)
                    entryView(tile, disclosure: true) { smallEntryLabel(tile) }
                        .background { MoneyHoverArea { trackDisclosureHover(target, phase: $0) } }
                        .onDisappear { clearDisclosureHover(target) }
                case let .period(period):
                    let target = HoverTarget.disclosurePeriod(period.id)
                    disclosedPeriod(period)
                        .background { MoneyHoverArea { trackDisclosureHover(target, phase: $0) } }
                        .onDisappear { clearDisclosureHover(target) }
                }
            }
        }
    }

    private func disclosedPeriod(_ period: PlacedPeriod) -> some View {
        let target = FocusTarget.period(period.id)
        let id = period.controlID + ".amounts"
        let amounts = periodAmounts(period)
        return Group {
            if period.hasClickTarget {
                disclosedPeriodLabel(period).accessibilityElement(children: .ignore)
            } else {
                Button {
                    activate(target, bucket: period.id, fromKeyboard: DeletionConfirmationFocus.keyboardEventIsCurrent)
                } label: { disclosedPeriodLabel(period) }
                    .buttonStyle(SpendingEntryButtonStyle(reduceMotion: accessibilitySettings.prefersReducedMotion) {
                        keyboardFocus = nil
                    })
                    .keyboardFocusableAction(focused: keyboardFocus == target) {
                        activate(target, bucket: period.id, fromKeyboard: true)
                    }
                    .focused($focus, equals: target)
            }
        }
        .accessibilityLabel(period.title)
        .accessibilityValue(amounts)
        .accessibilityIdentifier(id)
        .help("\(period.title) · \(amounts)")
        .uiSmokeControl(id: id, value: { amounts })
    }

    private func disclosedPeriodLabel(_ period: PlacedPeriod) -> some View {
        HStack(spacing: 8) {
            Text(period.title).lineLimit(2)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(period.disclosedTiles) { tile in
                    let id = tile.entry.controlID + (period.hasClickTarget ? ".amounts" : "")
                    Text(tile.amount).monospacedDigit()
                        .uiSmokeControl(id: id, value: { tile.amount })
                }
            }
            if !period.hasClickTarget && keyboardFocus == .period(period.id) {
                Circle().fill(ink).frame(width: 5, height: 5).accessibilityHidden(true)
            }
        }
        .font(.caption)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(period.tiles.contains(where: isLinked) ? palette.ink(for: colorScheme).opacity(highContrast ? 0.17 : 0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
    }

    private func periodAmounts(_ period: PlacedPeriod) -> String {
        let zero = MoneyAmount.format(0, locale: locale)
        return MoneyOperation.Kind.allCases.map { kind in
            let amount = period.tiles.first { $0.entry.kind == kind }?.amount ?? zero
            return "\(kindTitle(kind)) \(amount)"
        }.joined(separator: ", ")
    }

    private func periodView(_ period: PlacedPeriod) -> some View {
        let target = FocusTarget.period(period.id)
        let amounts = periodAmounts(period)
        return Group {
            if period.hasClickTarget {
                Button {
                    activate(target, bucket: period.id, fromKeyboard: DeletionConfirmationFocus.keyboardEventIsCurrent)
                } label: { periodLabel(period) }
                    .buttonStyle(SpendingEntryButtonStyle(reduceMotion: accessibilitySettings.prefersReducedMotion) {
                        keyboardFocus = nil
                    })
                    .keyboardFocusableAction(focused: keyboardFocus == target) {
                        activate(target, bucket: period.id, fromKeyboard: true)
                    }
                    .focused($focus, equals: target)
                    .accessibilityLabel(period.title)
                    .accessibilityValue(amounts)
                    .accessibilityIdentifier(period.controlID)
                    .help("\(period.title) · \(amounts)")
            } else {
                periodLabel(period)
                    .contentShape(periodShape(for: period.frame))
                    .help("\(period.title) · \(amounts)")
                    .accessibilityHidden(true)
            }
        }
        .uiSmokeControl(id: period.controlID, value: { amounts })
        .uiSmokeControl(id: period.controlID + ".title", value: { period.visibleTitle })
    }

    private func periodLabel(_ period: PlacedPeriod) -> some View {
        let shape = periodShape(for: period.frame)
        return ZStack(alignment: .topLeading) {
            ForEach(period.tiles) { tile in
                periodPiece(tile, in: period)
                    .position(x: tile.frame.midX - period.frame.minX, y: tile.frame.midY - period.frame.minY)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: period.frame.width, height: period.frame.height)
        .clipShape(shape)
        .overlay {
            if highContrast && period.hasClickTarget { shape.strokeBorder(ink) }
        }
        .overlay(alignment: .topTrailing) {
            if keyboardFocus == .period(period.id) {
                Circle().fill(ink).frame(width: 5, height: 5)
                    .padding(tileInset)
                    .accessibilityHidden(true)
            }
        }
    }

    private func periodPiece(_ tile: PlacedEntry, in period: PlacedPeriod) -> some View {
        let tone: MoneySpendingTileTone = tile.entry.kind == .expense ? .terracotta : .sage
        let id = tile.entry.controlID + (period.hasClickTarget ? "" : ".visual")
        return VStack(alignment: .leading, spacing: 2) {
            if let title = tile.periodTitle {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
            }
            if tile.showsAmount {
                Text(tile.amount)
                    .font(.system(size: amountFontSize))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .foregroundStyle(ink)
        .padding(tileInset)
        .frame(width: tile.frame.width, height: tile.frame.height, alignment: .topLeading)
        .clipped()
        .background(palette.spendingTileFill(tone, for: colorScheme, highContrast: highContrast))
        .overlay {
            if (!tile.showsAmount || period.showFullDisclosure) && isLinked(tile) {
                let lineWidth: CGFloat = highContrast ? 3 : 2
                if min(tile.frame.width, tile.frame.height) <= lineWidth * 2 {
                    Rectangle().fill(ink)
                } else {
                    Rectangle().strokeBorder(ink, lineWidth: lineWidth)
                }
            }
        }
        .uiSmokeControl(id: id, value: { tile.amount })
        .uiSmokeControl(id: containerID + ".focus." + id, action: {
            guard period.hasClickTarget else { return }
            focusEntry(.period(period.id))
        })
    }

    private func periodShape(for frame: CGRect) -> some InsettableShape {
        tileShape.inset(by: min(Self.tileGap / 2, min(frame.width, frame.height) / 8))
    }

    private func kindTitle(_ kind: MoneyOperation.Kind) -> String {
        AppText.string(kind == .income ? "money.income" : "money.expense")
    }

    private func entryView<Content: View>(_ tile: PlacedEntry, disclosure: Bool = false, @ViewBuilder label: () -> Content) -> some View {
        let entry = tile.entry
        let id = entry.controlID + (disclosure && tile.hasClickTarget ? ".amounts" : "")
        let target = FocusTarget.entry(entry.id, disclosure: disclosure)
        let kind = kindTitle(entry.kind)
        let value = tile.groupDetail.isEmpty ? tile.amount : "\(tile.amount) · \(tile.groupDetail)"
        return Group {
            if case let .group(group) = entry.subject {
                let meta = "desktop.money.spending.meta." + group.operations[0].id.uuidString
                    + (disclosure && tile.hasClickTarget ? ".amounts" : "")
                Group {
                    if showsPeriodGroups {
                        Button { selectGroup(group.id) } label: { label() }
                            .buttonStyle(SpendingEntryButtonStyle(reduceMotion: accessibilitySettings.prefersReducedMotion) {
                                keyboardFocus = nil
                            })
                            .keyboardFocusableAction(focused: keyboardFocus == target) { selectGroup(group.id) }
                            .focused($focus, equals: target)
                            .accessibilityAddTraits(selectedGroup == group.id ? .isSelected : [])
                            .disabled(!allowsGroupSelection)
                            .uiSmokeControl(id: containerID + ".focus." + id, action: { focusEntry(target) })
                    } else {
                        label().accessibilityElement(children: .ignore)
                    }
                }
                .uiSmokeControl(id: meta + ".title", value: { entry.title })
                .uiSmokeControl(id: meta + ".detail", value: { tile.groupDetail })
            } else {
                label().accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel(entry.title == kind ? kind : "\(entry.title), \(kind)")
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
        .help("\(entry.title) · \(value)")
        .uiSmokeControl(id: id, value: { tile.amount })
        // The outer group keeps its semantic identity. Replace the inner control
        // when a different member provides its opaque accessibility identifier.
        .id(id)
    }

    private func focusEntry(_ target: FocusTarget) {
        resetHover()
        keyboardFocus = target
        focus = target
    }

    private func activate(_ target: FocusTarget, bucket: MoneyChartPoint.Bucket, fromKeyboard: Bool) {
        keyboardFocus = fromKeyboard ? target : nil
        focusNavigation = fromKeyboard ? .drillDown : nil
        select(bucket)
    }

    private func tileLabel(_ tile: PlacedEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if tile.frame.width >= 58 && tile.frame.height >= 32 {
                Text(tile.entry.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            if tile.showsAmount {
                Text(tile.amount)
                    .font(.system(size: amountFontSize))
                    .monospacedDigit()
                    .fixedSize()
            }
            if !tile.visibleDetail.isEmpty {
                Text(tile.visibleDetail)
                    .font(.system(size: amountFontSize))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .foregroundStyle(ink)
        .padding(tileInset)
        .frame(width: tile.paintedFrame.width, height: tile.paintedFrame.height, alignment: .topLeading)
        .clipped()
        .background { tileBackground(tile) }
        .contentShape(Rectangle())
    }

    private func isSelected(_ tile: PlacedEntry) -> Bool {
        guard showsPeriodGroups, case let .group(group) = tile.entry.subject else { return false }
        return group.id == selectedGroup
    }

    private var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: tileCornerRadius) }

    private func tileBackground(_ tile: PlacedEntry) -> some View {
        let shape = tileShape
        let tones: [MoneySpendingTileTone] = tile.entry.kind == .expense ? [.clay, .terracotta, .brick] : [.sage, .fern, .pine]
        return shape.fill(palette.spendingTileFill(tones[tile.toneIndex], for: colorScheme, highContrast: highContrast))
            .overlay {
                if tile.needsDisclosure && isLinked(tile) {
                    let lineWidth: CGFloat = highContrast ? 3 : 2
                    if min(tile.frame.width, tile.frame.height) <= lineWidth * 2 {
                        shape.fill(ink)
                    } else {
                        shape.strokeBorder(ink, lineWidth: lineWidth)
                    }
                } else if isSelected(tile) {
                    shape.strokeBorder(ink, lineWidth: highContrast ? 3 : 2)
                } else if highContrast && tile.hasClickTarget {
                    shape.strokeBorder(ink)
                }
            }
    }

    private func smallEntryLabel(_ tile: PlacedEntry) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.entry.title).fixedSize(horizontal: false, vertical: true)
                if !tile.groupDetail.isEmpty {
                    Text(tile.groupDetail).foregroundStyle(secondary)
                }
            }
            Spacer(minLength: 0)
            Text(tile.amount).monospacedDigit().fixedSize()
        }
        .font(.caption)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: Self.smallerAmountsRowHeight, alignment: .leading)
        .background(isLinked(tile) || isSelected(tile) ? palette.ink(for: colorScheme).opacity(highContrast ? 0.17 : 0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
    }
}

private struct SpendingEntryButtonStyle: ButtonStyle {
    let reduceMotion: Bool
    let pointerPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.99 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { pressed in
                if pressed && !DeletionConfirmationFocus.keyboardEventIsCurrent { pointerPress() }
            }
    }
}

// AppKit keeps this tracking area attached to the visible map after a native
// editor sheet closes. The underlying SwiftUI controls still receive all clicks.
private struct MoneyHoverArea: NSViewRepresentable {
    let action: (HoverPhase) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
            owner: view, userInfo: nil))
        view.action = action
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.action = action
    }

    final class TrackingView: NSView {
        var action: ((HoverPhase) -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { track(event) }
        override func mouseMoved(with event: NSEvent) { track(event) }
        override func mouseExited(with event: NSEvent) { action?(.ended) }

        private func track(_ event: NSEvent) {
            guard let window, event.window === window, window.isKeyWindow, window.attachedSheet == nil else { return }
            let location = convert(event.locationInWindow, from: nil)
            action?(visibleRect.contains(location) ? .active(location) : .ended)
        }
    }
}
