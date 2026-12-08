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
    }

    struct Entry: Identifiable, Equatable {
        enum ID: Hashable {
            case month(MoneyMonth)
            case day(Day)
            case operation(UUID)

            var isOperation: Bool {
                if case .operation = self { return true }
                return false
            }

            var controlID: String {
                let prefix = "desktop.money.spending."
                switch self {
                case let .month(month):
                    return prefix + "month." + String(format: "%04d-%02d", month.year, month.month)
                case let .day(day):
                    return prefix + "day." + String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
                case let .operation(id):
                    return prefix + "operation." + id.uuidString
                }
            }
        }

        let id: ID
        let title: String
        let shortTitle: String
        let amount: Int64
    }

    let scope: Scope
    let entries: [Entry]
    let currentDay: Day
    @Binding var kind: MoneyOperation.Kind
    let select: (Entry.ID) -> Void
    let back: () -> Void
    let canGoBack: Bool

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
        case entry(Entry.ID)
        case smallerAmounts
    }

    private enum FocusNavigation: Equatable {
        case drillDown
        case goBack
    }

    private enum HoverTarget: Equatable {
        case tile(Entry.ID)
        case amount(Entry.ID)

        var id: Entry.ID {
            switch self {
            case let .tile(id), let .amount(id): return id
            }
        }
    }

    private final class CanvasPointer {
        private var frame = CGRect.zero
        // Keep the last window-local position without updating SwiftUI for each mouse movement.
        private var position: CGPoint?

        func move(to location: CGPoint) -> CGPoint? {
            position = location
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

        var id: Entry.ID { entry.id }
        var hasClickTarget: Bool { frame.width >= 32 && frame.height >= 28 }

        var paintedFrame: CGRect {
            let edge = MoneySpendingTiles.tileGap / 2
            return hasClickTarget ? frame.insetBy(dx: edge, dy: edge) : frame
        }
    }

    private struct PlacementInput: Equatable {
        let scope: Scope
        let kind: MoneyOperation.Kind
        let entries: [Entry]
        let size: CGSize
        let locale: Locale

        func signedAmount(_ value: Int64) -> String {
            if kind == .income { return "+" + MoneyAmount.format(value, locale: locale) }
            return MoneyAmount.format(-value, locale: locale)
        }
    }

    private final class PlacementCache {
        // Keep only the current layout. Hover and keyboard state never invalidate it.
        private var snapshot: (input: PlacementInput, placements: [PlacedEntry])?

        func placements(for input: PlacementInput, create: () -> [PlacedEntry]) -> [PlacedEntry] {
            if let snapshot, snapshot.input == input { return snapshot.placements }
            let placements = create()
            snapshot = (input, placements)
            return placements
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

    private var linkedEntryID: Entry.ID? {
        guard showsSmallAmounts && isEnabled else { return nil }
        if let hovered { return hovered.id }
        if case let .entry(id) = keyboardFocus { return id }
        return nil
    }

    private var heading: String {
        switch scope {
        case .months: return AppText.string("money.spending.byMonth")
        case .days: return AppText.string("money.spending.byDay")
        case .operations: return AppText.string("money.spending.byOperation")
        }
    }

    private var detail: String? {
        switch scope {
        case .months, .days(nil): return nil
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
        kind == .expense ? AppText.string("money.spending.emptyExpenses") : AppText.string("money.spending.emptyIncome")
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
            kindPicker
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
        .onChange(of: kind) { _ in resetHover() }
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

    private var kindPicker: some View {
        Picker(AppText.string("money.kind"), selection: $kind) {
            Text(AppText.string("money.history.expenses")).tag(MoneyOperation.Kind.expense)
            Text(AppText.string("money.history.income")).tag(MoneyOperation.Kind.income)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .tint(palette.selectedSegment(for: colorScheme, highContrast: highContrast))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("desktop.money.spending.kind")
        .uiSmokeControl(id: "desktop.money.spending.kind.expense", action: { kind = .expense }, value: { kind.rawValue })
        .uiSmokeControl(id: "desktop.money.spending.kind.income", action: { kind = .income })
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
            let preferred: Entry.ID = scope == .months ? .month(MoneyMonth(currentDay)) : .day(currentDay)
            let visible = placedEntries(at: width).filter(\.hasClickTarget)
            if let tile = visible.first(where: { $0.id == preferred }) ?? visible.first {
                return .entry(tile.id)
            }
        }
        return canGoBack ? .back : nil
    }

    private func placedEntries(at width: CGFloat) -> [PlacedEntry] {
        let input = PlacementInput(scope: scope, kind: kind, entries: entries,
                                   size: CGSize(width: width, height: mapHeight), locale: locale)
        return placementCache.placements(for: input) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: amountFontSize, weight: .regular)
            return MoneySpendingTreemap.tiles(amounts: input.entries.map(\.amount), size: input.size).map {
                let entry = input.entries[$0.index]
                let amount = input.signedAmount(entry.amount)
                let textWidth = $0.frame.width - Self.tileGap - tileInset * 2
                let fits = $0.frame.width >= 58 && $0.frame.height >= 47
                    && (amount as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1 <= textWidth
                return PlacedEntry(entry: entry, frame: $0.frame, toneIndex: $0.toneIndex, amount: amount, showsAmount: fits)
            }
        }
    }

    private var map: some View {
        let placed = placedEntries(at: width)
        let smallEntries = placed.filter { !$0.showsAmount }
        let linked = linkedEntryID
        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if entries.isEmpty { emptyMessage }
                ForEach(placed) { tile in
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
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .global) { phase in
                trackTileHover(phase, smallEntries: smallEntries)
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: updateCanvasFrame)
            smallerAmounts(smallEntries)
        }
        .uiSmokeControl(id: containerID + ".highlight", value: {
            smallEntries.first { $0.id == linked }?.id.controlID ?? ""
        })
    }

    private func updateCanvasFrame(_ frame: CGRect) {
        if width != frame.width { width = frame.width }
        if let location = canvasPointer.updateFrame(frame), showsSmallAmounts && isEnabled {
            updateTileHover(at: location, entries: placedEntries(at: frame.width))
        } else {
            clearTileHover()
        }
    }

    private func trackTileHover(_ phase: HoverPhase, smallEntries: [PlacedEntry]) {
        guard showsSmallAmounts && isEnabled else { return }
        switch phase {
        case let .active(position):
            if let location = canvasPointer.move(to: position) {
                updateTileHover(at: location, entries: smallEntries)
            } else {
                clearTileHover()
            }
        case .ended:
            canvasPointer.clear()
            clearTileHover()
        }
    }

    private func updateTileHover(at location: CGPoint, entries: [PlacedEntry]) {
        // Observe canvas coordinates so passive tiles retain their existing click behavior.
        let target = entries.first { tile in
            let frame = tile.paintedFrame
            return !tile.showsAmount && frame.contains(location) && tileShape.path(in: frame).contains(location)
        }.map { HoverTarget.tile($0.id) }
        if target != hovered && (target != nil || isTileHovered) { hovered = target }
    }

    private var isTileHovered: Bool {
        if case .tile = hovered { return true }
        return false
    }

    private func clearTileHover() {
        if isTileHovered { hovered = nil }
    }

    private func trackAmountHover(_ id: Entry.ID, phase: HoverPhase) {
        guard showsSmallAmounts && isEnabled else { return }
        switch phase {
        case .active:
            canvasPointer.clear()
            let target = HoverTarget.amount(id)
            if hovered != target { hovered = target }
        case .ended:
            clearAmountHover(id)
        }
    }

    private func clearAmountHover(_ id: Entry.ID) {
        if hovered == .amount(id) { hovered = nil }
    }

    private func resetHover() {
        canvasPointer.clear()
        hovered = nil
    }

    private func smallerAmounts(_ entries: [PlacedEntry]) -> some View {
        let visible = showsSmallAmounts || !entries.isEmpty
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
                if entries.isEmpty {
                    Text(AppText.string("money.spending.noSmallTiles"))
                        .font(.caption)
                        .foregroundStyle(secondary)
                } else {
                    smallAmountRows(entries)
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

    private func smallAmountRows(_ entries: [PlacedEntry]) -> some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(entries) { tile in
                let supplement = tile.hasClickTarget
                entryView(tile, supplement: supplement) { smallEntryLabel(tile, supplement: supplement) }
                    .onContinuousHover { trackAmountHover(tile.id, phase: $0) }
                    .onDisappear { clearAmountHover(tile.id) }
            }
        }
    }

    private func entryView<Content: View>(_ tile: PlacedEntry, supplement: Bool = false, @ViewBuilder label: () -> Content) -> some View {
        let entry = tile.entry
        let amount = tile.amount
        let id = supplement ? entry.id.controlID + ".amounts" : entry.id.controlID
        return Group {
            if entry.id.isOperation || supplement {
                label().accessibilityElement(children: .ignore)
            } else {
                Button {
                    activate(entry.id, fromKeyboard: DeletionConfirmationFocus.keyboardEventIsCurrent)
                } label: { label() }
                    .buttonStyle(SpendingEntryButtonStyle(reduceMotion: accessibilitySettings.prefersReducedMotion) {
                        keyboardFocus = nil
                    })
                    .keyboardFocusableAction { activate(entry.id, fromKeyboard: true) }
                    .focused($focus, equals: .entry(entry.id))
                .uiSmokeControl(id: containerID + ".focus." + id, action: {
                    resetHover()
                    keyboardFocus = .entry(entry.id)
                    focus = .entry(entry.id)
                })
            }
        }
        .accessibilityLabel(entry.title)
        .accessibilityValue(amount)
        .accessibilityIdentifier(id)
        .help("\(entry.title) · \(amount)")
        .uiSmokeControl(id: id, value: { amount })
    }

    private func activate(_ id: Entry.ID, fromKeyboard: Bool) {
        keyboardFocus = fromKeyboard ? .entry(id) : nil
        focusNavigation = fromKeyboard ? .drillDown : nil
        select(id)
    }

    private func tileLabel(_ tile: PlacedEntry) -> some View {
        let showTitle = tile.frame.width >= 58 && tile.frame.height >= 28
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if showTitle {
                    Text(tile.frame.width >= 128 ? tile.entry.title : tile.entry.shortTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                keyboardIndicator(tile.id)
            }
            if tile.showsAmount {
                Text(tile.amount)
                    .font(.system(size: amountFontSize))
                    .monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .foregroundStyle(ink)
        .padding(tileInset)
        .frame(width: tile.paintedFrame.width, height: tile.paintedFrame.height, alignment: .topLeading)
        .background { tileBackground(tile) }
    }

    private var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: tileCornerRadius) }

    private func tileBackground(_ tile: PlacedEntry) -> some View {
        let shape = tileShape
        let tones: [MoneySpendingTileTone] = kind == .expense ? [.clay, .terracotta, .brick] : [.sage, .fern, .pine]
        return shape.fill(palette.spendingTileFill(tones[tile.toneIndex], for: colorScheme, highContrast: highContrast))
            .overlay {
                if !tile.showsAmount && linkedEntryID == tile.id {
                    let lineWidth: CGFloat = highContrast ? 3 : 2
                    if min(tile.frame.width, tile.frame.height) <= lineWidth * 2 {
                        shape.fill(ink)
                    } else {
                        shape.strokeBorder(ink, lineWidth: lineWidth)
                    }
                } else if highContrast && tile.hasClickTarget {
                    shape.strokeBorder(ink)
                }
            }
    }

    @ViewBuilder
    private func keyboardIndicator(_ id: Entry.ID) -> some View {
        if keyboardFocus == .entry(id) {
            Circle().fill(ink).frame(width: 5, height: 5).accessibilityHidden(true)
        }
    }

    private func smallEntryLabel(_ tile: PlacedEntry, supplement: Bool) -> some View {
        HStack(spacing: 8) {
            Text(tile.entry.title).lineLimit(2)
            Spacer(minLength: 0)
            Text(tile.amount).monospacedDigit()
            if !supplement { keyboardIndicator(tile.id) }
        }
        .font(.caption)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(linkedEntryID == tile.id ? palette.ink(for: colorScheme).opacity(highContrast ? 0.17 : 0.10) : .clear,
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
