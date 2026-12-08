import AppKit
import CountdownCore
import SwiftUI

struct MoneySpendingTiles: View {
    static let scrollSpace = "money-overview"
    static let cardInset: CGFloat = 14
    static let smallerAmountsRowHeight: CGFloat = 28

    enum Scope: Hashable {
        case months
        case days(MoneyMonth?)
        case operations(Day)
    }

    struct Entry: Identifiable {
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
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings
    @State private var width: CGFloat = 0
    @State private var showsSmallAmounts = false
    @State private var smallAmountsHeight: CGFloat = 0
    @State private var disclosureHeight: CGFloat = 0
    @State private var focusNavigation: FocusNavigation?
    @State private var keyboardFocus: FocusTarget?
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

    private struct PlacedEntry: Identifiable {
        let entry: Entry
        let frame: CGRect
        let toneIndex: Int
        let amount: String
        let showsAmount: Bool

        var id: Entry.ID { entry.id }
        var hasClickTarget: Bool { frame.width >= 32 && frame.height >= 28 }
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
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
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
        .onChange(of: focus) { target in
            if DeletionConfirmationFocus.keyboardEventIsCurrent {
                keyboardFocus = target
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
            let visible = placedEntries.filter(\.hasClickTarget)
            if let tile = visible.first(where: { $0.id == preferred }) ?? visible.first {
                return .entry(tile.id)
            }
        }
        return canGoBack ? .back : nil
    }

    private var placedEntries: [PlacedEntry] {
        let font = NSFont.monospacedDigitSystemFont(ofSize: amountFontSize, weight: .regular)
        return MoneySpendingTreemap.tiles(amounts: entries.map(\.amount), size: CGSize(width: width, height: mapHeight)).map {
            let entry = entries[$0.index]
            let amount = signedAmount(entry)
            let textWidth = $0.frame.width - 2 - tileInset * 2
            let fits = $0.frame.width >= 58 && $0.frame.height >= 47
                && (amount as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1 <= textWidth
            return PlacedEntry(entry: entry, frame: $0.frame, toneIndex: $0.toneIndex, amount: amount, showsAmount: fits)
        }
    }

    private var map: some View {
        let placed = placedEntries
        let smallEntries = placed.filter { !$0.showsAmount }
        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if entries.isEmpty { emptyMessage }
                ForEach(placed) { tile in
                    Group {
                        if tile.hasClickTarget {
                            entryView(tile.entry) { tileLabel(tile) }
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
            smallerAmounts(smallEntries)
        }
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
            if !expanded { smallAmountsHeight = 0 }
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
                entryView(tile.entry, supplement: supplement) { smallEntryLabel(tile, supplement: supplement) }
            }
        }
    }

    private func entryView<Content: View>(_ entry: Entry, supplement: Bool = false, @ViewBuilder label: () -> Content) -> some View {
        let amount = signedAmount(entry)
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

    private func signedAmount(_ entry: Entry) -> String {
        if kind == .income { return "+" + MoneyAmount.format(entry.amount, locale: locale) }
        return MoneyAmount.format(-entry.amount, locale: locale)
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
        .frame(width: tile.frame.width - 2, height: tile.frame.height - 2, alignment: .topLeading)
        .background { tileBackground(tile) }
    }

    private func tileBackground(_ tile: PlacedEntry) -> some View {
        let shape = RoundedRectangle(cornerRadius: tileCornerRadius)
        let tones: [MoneySpendingTileTone] = kind == .expense ? [.clay, .terracotta, .brick] : [.sage, .fern, .pine]
        return shape.fill(palette.spendingTileFill(tones[tile.toneIndex], for: colorScheme, highContrast: highContrast))
            .overlay {
                if highContrast && tile.hasClickTarget {
                    shape.strokeBorder(ink, lineWidth: 1)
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
