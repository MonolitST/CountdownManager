import CountdownCore
import CountdownManagerUI
import Foundation

func testMoneyChartScale() {
    precondition(MoneyChartScale(maximum: 0).ticks == [300, 200, 100, 0])
    for amount in [1, 2, 3, 8, 100] as [Int64] {
        let scale = MoneyChartScale(maximum: amount)
        precondition(scale.ticks == scale.ticks.map { $0.rounded() }, "ticks must be whole kopecks")
        precondition(Set(scale.ticks).count == 4 && scale.fraction(for: amount) <= 1)
    }
    let scale = MoneyChartScale(maximum: 3_000_000)
    precondition(scale.fraction(for: 300_000) == 0.1)
    precondition(scale.fraction(for: 3_000_000) == 1)
    let history = MoneyChartScale(maximum: 1_650_000, intervals: 4)
    precondition(history.ticks == [2_000_000, 1_500_000, 1_000_000, 500_000, 0])
    precondition(history.fraction(for: 1_000_000) == 0.5)
    print("PASS money charts: distinct whole-kopeck ticks, proportional marks and shared monthly history scale")
    do {
        try testMoneyTodayBreakdown()
    } catch {
        preconditionFailure("Could not create Today chart fixtures: \(error)")
    }
    testMoneySpendingTreemap()
}

private func testMoneySpendingTreemap() {
    let wide = CGSize(width: 530, height: 232)
    let narrow = CGSize(width: 304, height: 240)
    let amounts: [Int64] = [100, 2100, 0, 700, 700, -30, 400, 500, 900]
    for size in [wide, narrow, CGSize(width: 152, height: 420)] {
        let tiles = MoneySpendingTreemap.tiles(amounts: amounts, size: size)
        precondition(tiles == MoneySpendingTreemap.tiles(amounts: amounts, size: size))
        precondition(tiles.map(\.index) == [1, 8, 3, 4, 7, 6, 0], "Ties keep the original order")
        checkTreemapAreas(tiles, amounts: amounts, size: size)
    }

    let square = CGSize(width: 200, height: 200)
    let equalAmounts: [Int64] = [100, 100, 100, 100]
    let equalTiles = MoneySpendingTreemap.tiles(amounts: equalAmounts, size: square)
    checkTreemapAreas(equalTiles, amounts: equalAmounts, size: square)
    for (index, tile) in equalTiles.enumerated() {
        for neighbor in equalTiles.prefix(index) {
            let contact = tile.frame.intersection(neighbor.frame)
            if !contact.isNull && (contact.width > 0 || contact.height > 0) {
                precondition(tile.toneIndex != neighbor.toneIndex, "An equal-size neighbor should have a distinct tone")
            }
        }
    }

    let extremeAmounts: [Int64] = [1, .max, 2, .max]
    let extremeTiles = MoneySpendingTreemap.tiles(amounts: extremeAmounts, size: wide)
    precondition(extremeTiles.count == extremeAmounts.count, "A tiny expense still has a tile for the small-amount fallback")
    checkTreemapAreas(extremeTiles, amounts: extremeAmounts, size: wide)

    let denseAmounts = (1...120).map(Int64.init)
    let denseTiles = MoneySpendingTreemap.tiles(amounts: denseAmounts, size: narrow)
    precondition(Set(denseTiles.map(\.index)) == Set(denseAmounts.indices))
    checkTreemapAreas(denseTiles, amounts: denseAmounts, size: narrow)

    precondition(MoneySpendingTreemap.tiles(amounts: [Int64](), size: wide).isEmpty)
    precondition(MoneySpendingTreemap.tiles(amounts: [0, -1], size: wide).isEmpty)
    precondition(MoneySpendingTreemap.tiles(amounts: [1], size: .zero).isEmpty)
    precondition(MoneySpendingTreemap.tiles(amounts: [1], size: CGSize(width: CGFloat.infinity, height: 240)).isEmpty)
    print("PASS Money spending map: proportional, deterministic geometry, nearby tones and exact small-item identities")
}

private func checkTreemapAreas(_ tiles: [MoneySpendingTreemap.Tile], amounts: [Int64], size: CGSize) {
    let availableArea = size.width * size.height
    let total = amounts.filter { $0 > 0 }.reduce(CGFloat.zero) { $0 + CGFloat($1) }
    let tolerance = max(size.width, size.height) * 0.000_000_001
    for (index, tile) in tiles.enumerated() {
        let frame = tile.frame
        precondition(frame.width > 0 && frame.height > 0, "Positive expenses keep a positive footprint")
        precondition(frame.minX >= 0 && frame.maxX <= size.width + tolerance)
        precondition(frame.minY >= 0 && frame.maxY <= size.height + tolerance)
        let expectedArea = availableArea * (CGFloat(amounts[tile.index]) / total)
        precondition(abs(frame.width * frame.height / expectedArea - 1) < 0.000_000_001)
        precondition((0...2).contains(tile.toneIndex))
        for previous in tiles.prefix(index) {
            let overlap = frame.intersection(previous.frame)
            precondition(overlap.isNull || overlap.width <= tolerance || overlap.height <= tolerance)
        }
    }
}

private func testMoneyTodayBreakdown() throws {
    let calendar = MoneyLedger.civilCalendar
    guard let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4)) else {
        preconditionFailure("Invalid civil day for Today chart fixtures")
    }
    let day = Day(date, calendar: calendar)
    let first = try MoneyOperation(kind: .expense, day: day, amount: 1_000_000, note: "  Перевод · номер 12  ")
    let second = try MoneyOperation(kind: .expense, day: day, amount: 1_000_000)
    let arrival = try MoneyOperation(kind: .income, day: day, amount: 3_000_000)
    let tinyIncome = try MoneyOperation(kind: .income, day: day, amount: 1)
    let breakdown = MoneyTodayBreakdown(operations: [first, tinyIncome, second, arrival])

    precondition(breakdown.totals.expenses == 2_000_000 && breakdown.totals.income == 3_000_001)
    let expenses = breakdown.segments(for: .expense)
    let income = breakdown.segments(for: .income)
    precondition(expenses.map(\.operation) == [first, second] && income.map(\.operation) == [tinyIncome, arrival])
    precondition(expenses[0].operation.note == "Перевод · номер 12" && expenses[1].operation.note.isEmpty)
    precondition(expenses[0].start == 0 && income[0].start == 0)
    precondition(expenses[0].end == expenses[1].start && income[0].end == income[1].start)
    precondition(expenses[1].end == breakdown.scale.fraction(for: 2_000_000)
                 && income[1].end == breakdown.scale.fraction(for: 3_000_001) && income[1].end <= 1)
    let firstFrame = expenses[0].frame(trackWidth: 360)
    let secondFrame = expenses[1].frame(trackWidth: 360)
    precondition(abs(firstFrame.width - secondFrame.width) < 0.000_001)
    precondition(abs(firstFrame.center + firstFrame.width / 2 - (secondFrame.center - secondFrame.width / 2)) < 0.000_001)
    precondition(income[0].needsSmallMarker(trackWidth: 360, pixelWidth: 0.5))
    precondition(!income[1].needsSmallMarker(trackWidth: 360, pixelWidth: 0.5))
    let tinyFrame = income[0].frame(trackWidth: 360)
    precondition(tinyFrame.width < 0.5)
    let markers = MoneyTodayBreakdown.smallMarkers(for: income, trackWidth: 360, pixelWidth: 0.5)
    precondition(markers.count == 1 && markers[0].center == 0.25 && markers[0].operations == [tinyIncome.id])

    let secondTinyIncome = try MoneyOperation(kind: .income, day: day, amount: 2)
    let clustered = MoneyTodayBreakdown(operations: [tinyIncome, secondTinyIncome, arrival])
    let clusteredSegments = clustered.segments(for: .income)
    let clusteredMarkers = MoneyTodayBreakdown.smallMarkers(for: clusteredSegments, trackWidth: 360, pixelWidth: 0.5)
    precondition(clusteredMarkers.count == 1 && clusteredMarkers[0].operations == [tinyIncome.id, secondTinyIncome.id])
    precondition(clusteredSegments[2].start == clustered.scale.fraction(for: 3),
                 "Shared small markers must not expand the quantitative segment geometry")

    let oneLaneCases: [(MoneyOperation.Kind, MoneyOperation.Kind, MoneyOperation)] = [(.expense, .income, first), (.income, .expense, arrival)]
    for (kind, otherKind, operation) in oneLaneCases {
        let oneLane = MoneyTodayBreakdown(operations: [operation])
        precondition(oneLane.segments(for: otherKind).isEmpty)
        precondition(oneLane.segments(for: kind).first?.end == oneLane.scale.fraction(for: operation.amount))
    }
    let empty = MoneyTodayBreakdown(operations: [])
    precondition(empty.totals == MoneyTotals([]))
    precondition(MoneyOperation.Kind.allCases.allSatisfy { empty.segments(for: $0).isEmpty })

    let twelve = try (0..<12).map { _ in try MoneyOperation(kind: .expense, day: day, amount: 1) }
    let itemized = MoneyTodayBreakdown(operations: twelve)
    precondition(!itemized.showsSummary && itemized.segments(for: .expense).map(\.id) == twelve.map(\.id))
    let summary = MoneyTodayBreakdown(operations: twelve + [arrival])
    precondition(summary.showsSummary && summary.count(for: .expense) == 12 && summary.count(for: .income) == 1)
    precondition(MoneyOperation.Kind.allCases.allSatisfy { summary.segments(for: $0).isEmpty })
    precondition(summary.summaryBarWidth(for: .expense, trackWidth: 360, pixelWidth: 0.5) == 0.5)
    precondition(summary.summaryBarWidth(for: .income, trackWidth: 360, pixelWidth: 0.5)
                 == CGFloat(summary.scale.fraction(for: arrival.amount)) * 360)
    let many = try (0..<120).map { _ in try MoneyOperation(kind: .expense, day: day, amount: 1) }
    let manyBreakdown = MoneyTodayBreakdown(operations: many)
    precondition(manyBreakdown.showsSummary && manyBreakdown.totals.expenses == 120)
    precondition(manyBreakdown.count(for: .expense) == 120 && manyBreakdown.segments(for: .expense).isEmpty)
    precondition(manyBreakdown.count(for: .income) == 0 && manyBreakdown.summaryBarWidth(for: .income, trackWidth: 360, pixelWidth: 0.5) == 0)
    print("PASS Money Today: exact signed totals, shared scale, small markers and a bounded itemized view")
}
