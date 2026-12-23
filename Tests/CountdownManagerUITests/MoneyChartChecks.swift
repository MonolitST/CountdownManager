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
        try testMoneyNameGroups()
        try testMoneyNameGroupChanges()
        try testDenseMoneyNameGroups()
    } catch {
        preconditionFailure("Could not create Money chart fixtures: \(error)")
    }
    testMoneySpendingTreemap()
    testMoneySpendingMosaic()
    testDenseMoneyMosaic()
}

private func testMoneyNameGroups() throws {
    let day = Day(Date(timeIntervalSince1970: 0), calendar: MoneyLedger.civilCalendar)
    let first = try MoneyOperation(kind: .expense, day: day, amount: 18_798, note: "еда")
    let second = try MoneyOperation(kind: .expense, day: day, amount: 13_999, note: "ЕдА")
    let other = try MoneyOperation(kind: .expense, day: day, amount: 88_000, note: "Снюс")
    let groceries = try MoneyOperation(kind: .expense, day: day, amount: 127_889, note: "Продукты")
    let income = try MoneyOperation(kind: .income, day: day, amount: 1, note: "ЕДА")
    let rows = [first, other, groceries, second, income]
    let groups = MoneyNameGroup.groups(rows)
    precondition(groups.count == 4 && groups.map(\.amount) == [32_797, 88_000, 127_889, 1])
    precondition(groups[0].operations == [first, second] && groups[0].title == "Еда")
    precondition(groups[0].kind == .expense && groups[0].share == 32_797.0 / 248_686.0)
    precondition(groups[0].percentage(locale: AppLanguage.english.locale) == "13.2%")
    precondition(groups[0].percentage(locale: AppLanguage.russian.locale).filter { !$0.isWhitespace } == "13,2%")
    precondition(groups[3].kind == .income && groups[3].share == 1 && groups[3].id != groups[0].id)
    precondition(groups[3].percentage(locale: AppLanguage.english.locale) == "100%")
    precondition(MoneyTotals(groups.flatMap(\.operations)) == MoneyTotals(rows))

    let unnamed = AppText.string("money.spending.unnamed")
    let labels = [
        "Продукты", "продукты", "прОдукты", "продуктЫ", "  ПРОДУКТЫ ",
        "продукты\u{a0}\u{202f}домой", "Продукты\t  домой", "Продукты-домой",
        "Продукты на дачу", "кофе", "кофё", "café", "CAFE", "", "  ", unnamed, "iPhone", "iPhone"
    ]
    let variants = try labels.map { try MoneyOperation(kind: .expense, day: day, amount: 1, note: $0) }
    let grouped = MoneyNameGroup.groups(variants)
    precondition(grouped.map(\.amount) == [5, 2, 1, 1, 1, 1, 1, 1, 2, 1, 2])
    precondition(grouped[0].title == "Продукты" && grouped[1].title == "Продукты домой")
    precondition(grouped[1].operations.map(\.note) == [labels[5], labels[6]], "Internal spacing in the journal must survive")
    precondition(grouped[8].title == unnamed && grouped[8].id != grouped[9].id, "An explicit label is not a blank note")
    let quoted = AppText.language == .russian ? "«\(unnamed)»" : "“\(unnamed)”"
    precondition(grouped[9].title == quoted)
    let alreadyQuoted = try MoneyOperation(kind: .expense, day: day, amount: 1, note: quoted)
    let collisions = MoneyNameGroup.groups([variants[15], alreadyQuoted, variants[13]])
    precondition(Set(collisions.map(\.title)).count == 3, "Preserve a literal quoted label alongside blank and literal")
    let otherKind = try MoneyOperation(kind: .income, day: day, amount: 1)
    precondition(MoneyNameGroup.groups([variants[15], otherKind]).first?.title == unnamed)
    precondition(grouped.last?.title == "iPhone")
    let distinct = try ["ıŞık", "ışık", "Işık", "iŞık"].map {
        try MoneyOperation(kind: .expense, day: day, amount: 100, note: $0)
    }
    let titles = MoneyNameGroup.groups(distinct)
    precondition(titles.count == 2 && titles[0].title != titles[1].title)
    precondition(titles.allSatisfy { $0.title.folding(options: .caseInsensitive, locale: nil) == $0.id.normalizedName })
    precondition(Set(grouped.map(\.id)).count == grouped.count)
    precondition(MoneyNameGroup.groups([]).isEmpty)
    print("PASS Money name groups: mixed case, whitespace, exact signed shares, original labels and distinct blank names")
}

private func testMoneyNameGroupChanges() throws {
    let today = Day(Date(timeIntervalSince1970: 86_400), calendar: MoneyLedger.civilCalendar)
    let yesterday = Day(Date(timeIntervalSince1970: 0), calendar: MoneyLedger.civilCalendar)
    let old = try MoneyOperation(kind: .expense, day: yesterday, amount: 150, note: "Еда")
    let new = try MoneyOperation(kind: .expense, day: today, amount: 250, note: "ЕДА")
    let period = MoneyNameGroup.groups([new, old])
    precondition(period.count == 1 && period[0].operations == [new, old] && period[0].amount == 400)
    let moved = try MoneyOperation(id: new.id, kind: .expense, day: yesterday, amount: 251, note: "еда")
    let journal = [moved, old]
    precondition(MoneyNameGroup.groups(journal.filter { $0.day == today }).isEmpty)
    let previous = MoneyNameGroup.groups(journal.filter { $0.day == yesterday })
    precondition(previous.count == 1 && previous[0].amount == 401 && previous[0].id == period[0].id)
    let renamed = try MoneyOperation(id: moved.id, kind: .expense, day: yesterday, amount: 251, note: "Еда домой")
    let split = MoneyNameGroup.groups([renamed, old])
    precondition(split.map(\.amount) == [251, 150] && split[1].id == period[0].id && split[1].operations == [old])
    let remaining = MoneyNameGroup.groups([old])
    precondition(remaining.count == 1 && remaining[0].share == 1 && remaining[0].id == period[0].id)
    print("PASS Money group membership: period, day move, amount correction, rename and deletion")
}

private func testDenseMoneyNameGroups() throws {
    let day = Day(Date(timeIntervalSince1970: 0), calendar: MoneyLedger.civilCalendar)
    let prefix = String(repeating: "a", count: MoneyOperation.maximumNoteLength - 3)
    let dense = try (0..<360).map {
        try MoneyOperation(kind: .income, day: day, amount: MoneyAmount.maximum, note: prefix + String($0 % 120))
    }
    let tiny = try MoneyOperation(kind: .income, day: day, amount: 1)
    let groups = MoneyNameGroup.groups(dense + [tiny])
    precondition(groups.count == 121 && groups.dropLast().allSatisfy { $0.amount == 3 * MoneyAmount.maximum })
    precondition(groups.reduce(Int64.zero) { $0 + $1.amount } == 360 * MoneyAmount.maximum + 1)
    let uneven = MoneyNameGroup.groups([dense[0], tiny])
    precondition(uneven.map { $0.percentage(locale: AppLanguage.english.locale) } == [">99.9%", "<0.1%"])
    print("PASS dense Money name groups: exact wide totals, long titles and nonzero tiny shares")
}

private typealias MosaicEntry = (amount: Int64, kind: MoneyOperation.Kind, bucket: Int)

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
    let total = amounts.filter { $0 > 0 }.reduce(CGFloat.zero) { $0 + CGFloat($1) }
    checkTreemapGeometry(tiles, size: size) { CGFloat(amounts[$0]) / total }
}

private func testMoneySpendingMosaic() {
    let entries: [MosaicEntry] = [
        (100, .expense, 0), (7_500, .income, 0), (0, .expense, 1), (300, .expense, 2), (2_500, .income, 2)
    ]
    let wide = CGSize(width: 708, height: 244)
    let narrow = CGSize(width: 300, height: 244)
    let expectedFractions: [CGFloat] = [0.125, 0.375, 0, 0.375, 0.125]
    for size in [wide, narrow] {
        let tiles = MoneySpendingTreemap.mosaicTiles(entries: entries, size: size)
        precondition(tiles == MoneySpendingTreemap.mosaicTiles(entries: entries, size: size))
        precondition(tiles.map(\.index) == [1, 0, 3, 4], "Consecutive periods stay chronological and both kinds share each period")
        checkTreemapGeometry(tiles, size: size) { expectedFractions[$0] }

        let firstPeriod = tiles[0].frame.union(tiles[1].frame)
        let lastPeriod = tiles[2].frame.union(tiles[3].frame)
        precondition(firstPeriod == CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
        precondition(lastPeriod == CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        if size == wide {
            precondition(tiles[0].frame.maxX == tiles[1].frame.minX, "A wide period splits side by side")
        } else {
            precondition(tiles[0].frame.maxY == tiles[1].frame.minY, "A tall period splits vertically")
        }
    }

    let singleKind: [MosaicEntry] = [(.max, .income, 0), (0, .expense, 0), (.max, .income, 1), (1, .income, 2)]
    let singleKindTiles = MoneySpendingTreemap.mosaicTiles(entries: singleKind, size: wide)
    precondition(singleKindTiles.map(\.index) == [0, 2, 3], "A small amount retains its identity after large amounts")
    let total = CGFloat(Int64.max) * 2 + 1
    checkTreemapGeometry(singleKindTiles, size: wide) { CGFloat(singleKind[$0].amount) / total }

    let operations: [MosaicEntry] = (1...120).map { (Int64($0), $0.isMultiple(of: 2) ? .income : .expense, 0) }
    let operationTiles = MoneySpendingTreemap.mosaicTiles(entries: operations, size: narrow)
    precondition(Set(operationTiles.map(\.index)) == Set(operations.indices))
    checkTreemapGeometry(operationTiles, size: narrow) { index in
        let kindTotal: CGFloat = operations[index].kind == .income ? 3_660 : 3_600
        return CGFloat(operations[index].amount) / (kindTotal * 2)
    }

    precondition(MoneySpendingTreemap.mosaicTiles(entries: [MosaicEntry](), size: wide).isEmpty)
    precondition(MoneySpendingTreemap.mosaicTiles(entries: [(0, .income, 0), (-1, .expense, 0)], size: wide).isEmpty)
    precondition(MoneySpendingTreemap.mosaicTiles(entries: entries, size: .zero).isEmpty)
    print("PASS Money mosaic: chronological contiguous periods, independent areas and dense mixed operations")
}

private func testDenseMoneyMosaic() {
    let expenses: [Int64] = [
        14_200, 4_800, 9_800, 4_200, 55_000, 10_500, 18_200, 14_200, 22_500, 12_400,
        3_100, 6_400, 4_200, 16_800, 21_600, 5_800, 41_800, 14_700, 178_000, 84_200,
        17_900, 4_000, 9_800, 16_800, 69_000, 14_000, 20_700, 166_000, 6_000, 2_100, 0
    ]
    let income: [Int64] = [
        0, 6_800, 0, 1_800, 192_000, 0, 4_000, 7_500, 0, 14_200, 0, 8_100, 286_000, 0, 6_800, 8_700,
        0, 0, 3_600, 151_000, 0, 9_200, 6_500, 0, 26_500, 48_000, 0, 132_000, 0, 6_500, 0
    ]
    let entries: [MosaicEntry] = expenses.indices.flatMap { index in
        [(expenses[index], .expense, index + 1), (income[index], .income, index + 1)]
    }
    for size in [CGSize(width: 710, height: 244), CGSize(width: 350, height: 244)] {
        let tiles = MoneySpendingTreemap.mosaicTiles(entries: entries, size: size)
        let activeIndices = entries.indices.filter { entries[$0].amount > 0 }
        precondition(Set(tiles.map(\.index)) == Set(activeIndices) && tiles.count == activeIndices.count)
        checkTreemapGeometry(tiles, size: size) { index in
            let total = entries[index].kind == .expense ? expenses.reduce(0, +) : income.reduce(0, +)
            return CGFloat(entries[index].amount) / (CGFloat(total) * 2)
        }

        let periods = Dictionary(grouping: tiles) { entries[$0.index].bucket }
        precondition(Set(periods.keys) == Set(1...30), "The empty day does not get a phantom tile")
        let frames = (1...30).compactMap { day in
            periods[day]?.reduce(CGRect.null) { $0.union($1.frame) }
        }
        let columns = Dictionary(grouping: frames, by: \.minX)
        precondition(columns.count < frames.count / 2 && columns.values.contains { $0.count >= 3 },
                     "A dense range needs compact multi-date columns")
        let tolerance: CGFloat = 0.000_001
        for (previous, next) in zip(frames, frames.dropFirst()) {
            if previous.minX == next.minX {
                precondition(abs(next.minY - previous.maxY) < tolerance, "Dates stack chronologically within each column")
            } else {
                precondition(abs(next.minX - previous.maxX) < tolerance && next.minY == 0,
                             "Columns advance left to right with the earliest remaining date at the top")
                precondition(abs(previous.maxY - size.height) < tolerance)
            }
        }
    }
    print("PASS dense Money mosaic: compact ordered columns keep chronology, scale and coverage at two canvas widths")
}

private func checkTreemapGeometry(
    _ tiles: [MoneySpendingTreemap.Tile], size: CGSize, expectedFraction: (Int) -> CGFloat
) {
    let availableArea = size.width * size.height
    let tolerance = max(size.width, size.height) * 0.000_000_001
    var occupiedArea: CGFloat = 0
    for (index, tile) in tiles.enumerated() {
        let frame = tile.frame
        precondition(frame.width > 0 && frame.height > 0, "Positive amounts keep a positive footprint")
        precondition(frame.minX >= 0 && frame.maxX <= size.width + tolerance)
        precondition(frame.minY >= 0 && frame.maxY <= size.height + tolerance)
        let area = frame.width * frame.height
        let expectedArea = availableArea * expectedFraction(tile.index)
        precondition(abs(area / expectedArea - 1) < 0.000_000_001)
        occupiedArea += area
        precondition((0...2).contains(tile.toneIndex))
        for previous in tiles.prefix(index) {
            let overlap = frame.intersection(previous.frame)
            precondition(overlap.isNull || overlap.width <= tolerance || overlap.height <= tolerance)
        }
    }
    precondition(abs(occupiedArea / availableArea - 1) < 0.000_000_001, "Tiles fill the rectangle")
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
