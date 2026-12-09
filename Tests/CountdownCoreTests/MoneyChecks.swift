import CountdownCore
import Foundation

func testMoneyAmountsAndCalendarBuckets() throws {
    precondition(MoneyAmount.permitsDraft("") && MoneyAmount.permitsDraft("25,"))
    precondition(!MoneyAmount.permitsDraft("12п") && !MoneyAmount.permitsDraft("15.003"))
    precondition(!MoneyAmount.permitsDraft("12\n") && !MoneyAmount.permitsDraft("1,2.3"))
    precondition(MoneyAmount.parse("1\u{202F}234,56") == 123_456)
    precondition(MoneyAmount.parse("782.09") == 78_209 && MoneyAmount.parse(",1") == 10)
    precondition(MoneyAmount.parse("9 999 999,99") == MoneyAmount.maximum)
    for invalid in ["12 34,56", "10 000 000", "0", "0.000", "-5", "123x", "15,"] {
        precondition(MoneyAmount.parse(invalid) == nil, "Accepted invalid amount \(invalid)")
    }
    precondition(MoneyAmount.permitsBalanceDraft("-") && MoneyAmount.permitsBalanceDraft("−2,"))
    precondition(!MoneyAmount.permitsBalanceDraft("12-") && !MoneyAmount.permitsBalanceDraft("--1"))
    precondition(MoneyAmount.parseBalance("0") == 0 && MoneyAmount.parseBalance("-0,01") == -1)
    precondition(MoneyAmount.parseBalance("−1\u{202F}234,56") == -123_456)
    let pastedBalance = " −1\u{202F}234,56 "
    precondition(MoneyAmount.permitsBalanceDraft(pastedBalance) && MoneyAmount.parseBalance(pastedBalance) == -123_456)
    precondition(MoneyAmount.parseBalance("92233720368547758.07") == .max)
    precondition(MoneyAmount.parseBalance("-92233720368547758.08") == .min)
    precondition(MoneyAmount.parseBalance("92233720368547758.08") == nil)
    precondition(MoneyAmount.parseBalance("-92233720368547758.09") == nil)
    for invalid in ["-", "−", "12 34,56", "0.000", "123x", "15,", "+1"] {
        precondition(MoneyAmount.parseBalance(invalid) == nil, "Accepted invalid balance \(invalid)")
    }
    let locale = Locale(identifier: "ru_RU")
    precondition(MoneyAmount.format(123_456, locale: locale).filter { !$0.isWhitespace } == "1234,56₽")
    precondition(MoneyAmount.formatBalance(123_450, locale: locale).filter { !$0.isWhitespace } == "1234,50₽")
    precondition(MoneyAmount.formatBalance(123_400, locale: locale).filter { !$0.isWhitespace } == "1234₽")
    let wideBalance = MoneyAmount.formatBalance(Decimal(Int64.max) + 1, locale: locale)
    precondition(wideBalance.filter { !$0.isWhitespace } == "92233720368547758,08₽")

    let today = moneyDay(2026, 1, 3)
    let quarterStart = MoneyPeriod.threeMonths.firstDay(through: today)
    let halfYearStart = MoneyPeriod.sixMonths.firstDay(through: today)
    let yearStart = MoneyPeriod.twelveMonths.firstDay(through: today)
    precondition(quarterStart == moneyDay(2025, 11, 1))
    precondition(MoneyPeriod.threeMonths.firstDay(through: moneyDay(1, 2, 1)) == MoneyLedger.firstSupportedDay)
    precondition(MoneyPeriod.threeMonths.usesMonthlyBuckets && MoneyPeriod.all.usesMonthlyBuckets)
    precondition(halfYearStart == moneyDay(2025, 8, 1))
    precondition(MoneyPeriod.sixMonths.firstDay(through: moneyDay(1, 2, 1)) == MoneyLedger.firstSupportedDay)
    precondition(yearStart == moneyDay(2025, 2, 1))
    precondition(MoneyPeriod.sevenDays.firstDay(through: today) == moneyDay(2025, 12, 28))
    precondition(MoneyPeriod.thirtyDays.firstDay(through: today) == moneyDay(2025, 12, 5))
    precondition(MoneyMonth(moneyDay(2024, 2, 1)).lastDay == moneyDay(2024, 2, 29))
    precondition(MoneyMonth(MoneyLedger.firstSupportedDay).adding(-1) == nil)
    precondition(MoneyLedger.adjacentDay(MoneyLedger.firstSupportedDay, by: -1) == nil)
    precondition(MoneyMonth(moneyDay(9999, 12, 1)).adding(1) == nil)
    let apiaMissingDay = moneyDay(2011, 12, 30)
    let bridged = Day(apiaMissingDay.date(calendar: MoneyLedger.civilCalendar), calendar: MoneyLedger.civilCalendar)
    precondition(bridged == apiaMissingDay, "A UTC editor bridge must preserve a date skipped by a local calendar")

    let expense = try MoneyOperation(kind: .expense, day: moneyDay(2025, 12, 31), amount: 12_905, note: "  Бензин  ")
    let income = try MoneyOperation(kind: .income, day: today, amount: 30_000)
    let future = try MoneyOperation(kind: .expense, day: moneyDay(2026, 1, 4), amount: 15)
    let oldEntry = try MoneyOperation(kind: .expense, day: moneyDay(2022, 3, 15), amount: 19)
    let operations = [expense, income, future, oldEntry]
    let allStart = MoneyPeriod.all.firstDay(through: today, operations: operations)
    precondition(allStart == moneyDay(2022, 3, 1))
    precondition(MoneyPeriod.all.firstDay(through: today, operations: [future]) == moneyDay(2026, 1, 1))
    precondition(MoneyPeriod.all.firstDay(through: today) == moneyDay(2026, 1, 1))
    let allMonths = MoneyLedger.monthBuckets(operations, from: MoneyMonth(allStart), through: today)
    precondition(allMonths.first?.totals == MoneyTotals([oldEntry]))
    precondition(allMonths.dropFirst().first?.totals == MoneyTotals([]))
    precondition(allMonths.last?.totals == MoneyTotals([income]))
    precondition(expense.note == "Бензин")
    let totals = MoneyTotals([expense, income])
    precondition(totals.expenses == 12_905 && totals.income == 30_000 && totals.balance == 17_095)
    let days = MoneyLedger.dayBuckets(operations, from: moneyDay(2025, 12, 31), through: today)
    precondition(days.map(\.day) == [moneyDay(2025, 12, 31), moneyDay(2026, 1, 1), moneyDay(2026, 1, 2), today])
    precondition(days.map { $0.totals.balance } == [-12_905, 0, 0, 30_000])
    let months = MoneyLedger.monthBuckets(operations, from: MoneyMonth(yearStart), through: today)
    precondition(months.count == 12 && months.last?.month == MoneyMonth(today))
    precondition(months[10].totals.expenses == 12_905 && months[11].totals == MoneyTotals([income]))
    let halfYear = MoneyLedger.monthBuckets(operations, from: MoneyMonth(halfYearStart), through: today)
    precondition(halfYear.map(\.month) == Array(months.suffix(6)).map(\.month))
    precondition(halfYear.last?.totals == MoneyTotals([income]))
    let monthsForReports = MoneyLedger.availableMonths(operations, through: today)
    precondition(monthsForReports.count == 13 && monthsForReports.first == MoneyMonth(today))
    precondition(monthsForReports.last == MoneyMonth(oldEntry.day))
    print("PASS money amounts and periods: exact cents, numeric input, calendar boundaries and no future buckets")
    try testMoneyMonthlyHistory()
}

private func testMoneyMonthlyHistory() throws {
    let today = moneyDay(2026, 1, 3)
    let firstIncome = try MoneyOperation(kind: .income, day: moneyDay(2025, 5, 27), amount: 7_000)
    let decemberExpense = try MoneyOperation(kind: .expense, day: moneyDay(2025, 12, 28), amount: 701)
    let januaryExpense = try MoneyOperation(kind: .expense, day: moneyDay(2026, 1, 2), amount: 2)
    let sameDayExpense = try MoneyOperation(kind: .expense, day: januaryExpense.day, amount: 1)
    let januaryIncome = try MoneyOperation(kind: .income, day: today, amount: 90_000)
    let futureExpense = try MoneyOperation(kind: .expense, day: moneyDay(2026, 1, 4), amount: 999_999)
    let futureIncome = try MoneyOperation(kind: .income, day: moneyDay(2026, 2, 1), amount: 999_999)
    let operations = [futureExpense, januaryExpense, firstIncome, januaryIncome, sameDayExpense, decemberExpense, futureIncome]

    let november = MoneyMonth(moneyDay(2025, 11, 1))
    let december = MoneyMonth(decemberExpense.day)
    let january = MoneyMonth(today)
    let threeMonths = MoneyMonthlyHistory(operations: operations, today: today, range: .threeMonths)
    precondition(threeMonths.points.map(\.month) == [november, december, january])
    precondition(threeMonths.points.map(\.totals.expenses) == [0, 701, 3])
    precondition(threeMonths.points.map(\.totals.income) == [0, 0, 90_000])

    let sixMonths = MoneyMonthlyHistory(operations: operations, today: today, range: .sixMonths)
    precondition(sixMonths.points.count == 6 && sixMonths.points.first?.month == MoneyMonth(moneyDay(2025, 8, 1)))
    precondition(sixMonths.points.suffix(3).map(\.totals) == threeMonths.points.map(\.totals))

    let annualStart = moneyDay(2025, 2, 1)
    let januaryLastDay = moneyDay(2025, 1, 31)
    let firstInYear = try MoneyOperation(kind: .income, day: annualStart, amount: 1_111)
    let beforeYear = try MoneyOperation(kind: .expense, day: januaryLastDay, amount: 2_222)
    let twelveMonths = MoneyMonthlyHistory(operations: operations + [beforeYear, firstInYear],
                                           today: today, range: .twelveMonths, revealing: MoneyMonth(januaryLastDay))
    precondition(MoneyHistoryRange.allCases == [.threeMonths, .sixMonths, .twelveMonths, .all])
    precondition(twelveMonths.points.count == 12 && twelveMonths.points.first?.month == MoneyMonth(annualStart))
    precondition(twelveMonths.points.first?.totals == MoneyTotals([firstInYear]))
    precondition(twelveMonths.points[1].totals == MoneyTotals([]))
    precondition(twelveMonths.points.suffix(6).map(\.totals) == sixMonths.points.map(\.totals))

    let all = MoneyMonthlyHistory(operations: operations, today: today, range: .all)
    precondition(all.points.count == 9 && all.points.first?.month == MoneyMonth(firstIncome.day))
    precondition(all.points.first?.totals == MoneyTotals([firstIncome]))
    precondition(all.points.last?.month == january)
    precondition(all.points.last?.totals == MoneyTotals([januaryExpense, sameDayExpense, januaryIncome]))

    let earlierMonth = MoneyMonth(moneyDay(2025, 3, 15))
    let expanded = MoneyMonthlyHistory(operations: operations, today: today, range: .all, revealing: earlierMonth)
    precondition(expanded.points.first?.month == earlierMonth)
    precondition(expanded.points.first?.totals == MoneyTotals([]))
    let clipped = MoneyMonthlyHistory(operations: [decemberExpense], today: today, range: .sixMonths)
    precondition(clipped.points.map(\.month) == [december, january])
    let clippedYear = MoneyMonthlyHistory(operations: [decemberExpense], today: today, range: .twelveMonths)
    precondition(clippedYear.points.map(\.month) == [december, january])

    let empty = MoneyMonthlyHistory(operations: [futureExpense, futureIncome], today: today, range: .all,
                                   revealing: MoneyMonth(futureIncome.day))
    precondition(empty.points.map(\.month) == [january] && empty.points.map(\.totals) == [MoneyTotals([])])
    let revealedEmpty = MoneyMonthlyHistory(operations: [], today: today, range: .all, revealing: december)
    precondition(revealedEmpty.points.map(\.month) == [december, january])
    precondition(revealedEmpty.points.allSatisfy { $0.totals == MoneyTotals([]) })
    let firstMonth = MoneyMonth(MoneyLedger.firstSupportedDay)
    precondition(MoneyHistoryRange.sixMonths.firstMonth(from: firstMonth, through: MoneyMonth(moneyDay(1, 2, 1))) == firstMonth)
    precondition(MoneyHistoryRange.twelveMonths.firstMonth(from: firstMonth, through: MoneyMonth(moneyDay(1, 2, 1))) == firstMonth)
    precondition(MoneyHistoryRange.all.firstMonth(from: MoneyMonth(futureIncome.day), through: january) == january)
    print("PASS monthly money history: actual monthly totals, year crossing, zero months, current partial month and bounded ranges")
}

func testMoneyRepositoryDurabilityAndIsolation() async throws {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent("CountdownMoney-\(UUID().uuidString)")
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: directory) }
    let url = directory.appendingPathComponent("money.json")
    let eventURL = directory.appendingPathComponent("countdowns.json")
    let recordURL = directory.appendingPathComponent("records.json")
    let eventBytes = Data("event snapshot".utf8)
    let recordBytes = Data("record snapshot".utf8)
    try eventBytes.write(to: eventURL)
    try recordBytes.write(to: recordURL)

    let expense = try MoneyOperation(kind: .expense, day: moneyDay(2026, 1, 3), amount: 12_905, note: "Бензин")
    let income = try MoneyOperation(kind: .income, day: expense.day, amount: 30_000, note: "Заказ")
    let repository = MoneyRepository(fileURL: url)
    let empty = try await repository.load()
    precondition(empty.isEmpty && !manager.fileExists(atPath: url.path))
    try await repository.save([expense, income])
    let restarted = MoneyRepository(fileURL: url)
    let restored = try await restarted.load()
    precondition(restored == [expense, income])
    do {
        try await restarted.save([income, income])
        preconditionFailure("Duplicate identities must not be persisted")
    } catch MoneyLedgerError.duplicateOperation {}
    let stillRestored = try await restarted.load()
    precondition(stillRestored == [expense, income])

    try await restarted.save([income])
    do {
        try await repository.save([expense])
        preconditionFailure("A stale ledger owner must preserve the newer snapshot")
    } catch MoneyLedgerError.snapshotChanged {}
    let afterDeletion = try await restarted.load()
    precondition(afterDeletion == [income])

    let malformed = Data("invalid money data".utf8)
    try malformed.write(to: url, options: .atomic)
    do {
        _ = try await restarted.load()
        preconditionFailure("Malformed local money data must not become an empty ledger")
    } catch is DecodingError {}
    do {
        try await restarted.save([])
        preconditionFailure("A failed read must not authorize an overwrite")
    } catch MoneyLedgerError.unavailable {}
    let preserved = try Data(contentsOf: url)
    precondition(preserved == malformed)

    let invalidValue = """
    [{"id":"\(income.id)","kind":"income","day":{"year":2026,"month":1,"day":3},"amount":0,"note":""}]
    """
    try Data(invalidValue.utf8).write(to: url, options: .atomic)
    do {
        _ = try await restarted.load()
        preconditionFailure("Out-of-range money values must be rejected on read")
    } catch MoneyLedgerError.amount {}

    let recovered = try JSONEncoder().encode([income])
    try recovered.write(to: url, options: .atomic)
    let reloaded = try await restarted.load()
    precondition(reloaded == [income])
    try await restarted.save([])
    let reopened = try await MoneyRepository(fileURL: url).load()
    precondition(reopened.isEmpty)
    let retainedEvents = try Data(contentsOf: eventURL)
    let retainedRecords = try Data(contentsOf: recordURL)
    precondition(retainedEvents == eventBytes && retainedRecords == recordBytes)
    for name in ["new", "existing"] {
        let target = directory.appendingPathComponent(name, isDirectory: true).appendingPathComponent("money.json")
        if name == "existing" {
            let initial = MoneyRepository(fileURL: target)
            _ = try await initial.load()
            try await initial.save([expense, income])
        }
        try await testConcurrentMoneyWriters(at: target, first: expense, second: income)
    }
    print("PASS money persistence: independent snapshots, retry, stale/concurrent writers and corrupt-value protection")
    try await testMoneyBalanceSnapshotIsolation(at: directory.appendingPathComponent("balance"))
}

private func testMoneyBalanceSnapshotIsolation(at directory: URL) async throws {
    let operationsURL = directory.appendingPathComponent("money.json")
    let balanceURL = directory.appendingPathComponent("money-balance.json")
    let today = moneyDay(2026, 1, 3)
    let operationWriter = MoneyRepository(fileURL: operationsURL)
    let balanceWriter = MoneyRepository(fileURL: operationsURL)
    _ = try await operationWriter.load()
    _ = try await balanceWriter.load()

    try await balanceWriter.saveBalance(0, on: today)
    precondition(!FileManager.default.fileExists(atPath: operationsURL.path),
                 "A checkpoint write must not create a missing legacy operations file")
    let operation = try MoneyOperation(kind: .income, day: today, amount: 321)
    do {
        try await operationWriter.save([operation])
        preconditionFailure("An operations write must observe competing checkpoint changes")
    } catch MoneyLedgerError.snapshotChanged {}
    let reloaded = try await operationWriter.loadJournal()
    precondition(reloaded.operations.isEmpty && reloaded.currentBalance == 0)

    let anchorBytes = try Data(contentsOf: balanceURL)
    let newBalance = try await operationWriter.save([operation])
    let retainedAnchor = try Data(contentsOf: balanceURL)
    precondition(newBalance == 321 && anchorBytes == retainedAnchor,
                 "Operation writes must compute the balance without rewriting the checkpoint file")
    do {
        try await balanceWriter.saveBalance(777, on: today)
        preconditionFailure("A checkpoint write must observe competing operations changes")
    } catch MoneyLedgerError.snapshotChanged {}
    let committed = try await balanceWriter.loadJournal()
    let legacyBytes = try Data(contentsOf: operationsURL)
    let legacyRows = try JSONDecoder().decode([MoneyOperation].self, from: legacyBytes)
    precondition(committed.currentBalance == 321 && committed.operations == [operation] && legacyRows == committed.operations)
    try await balanceWriter.saveBalance(777, on: today)
    let retainedLegacy = try Data(contentsOf: operationsURL)
    precondition(retainedLegacy == legacyBytes, "Reconciliation must preserve the existing operations file byte for byte")

    let corrupt = Data("invalid checkpoint".utf8)
    try corrupt.write(to: balanceURL, options: .atomic)
    do {
        _ = try await balanceWriter.loadJournal()
        preconditionFailure("A corrupt checkpoint must not appear as an unconfigured balance")
    } catch is DecodingError {}
    do {
        try await balanceWriter.saveBalance(100, on: today)
        preconditionFailure("A failed checkpoint load must prevent overwriting the unreadable checkpoint")
    } catch MoneyLedgerError.unavailable {}
    let retainedCorruption = try Data(contentsOf: balanceURL)
    let retainedRows = try Data(contentsOf: operationsURL)
    precondition(retainedCorruption == corrupt && retainedRows == legacyBytes)
    print("PASS money balance persistence: legacy array compatibility, single-file commits, stale writers and corrupt checkpoint")
}

private func testConcurrentMoneyWriters(at url: URL, first: MoneyOperation, second: MoneyOperation) async throws {
    let firstWriter = MoneyRepository(fileURL: url)
    let secondWriter = MoneyRepository(fileURL: url)
    let firstSnapshot = try await firstWriter.load()
    let secondSnapshot = try await secondWriter.load()
    precondition(firstSnapshot == secondSnapshot)
    async let firstWon = saveMoneySnapshot([first], to: firstWriter)
    async let secondWon = saveMoneySnapshot([second], to: secondWriter)
    let (didCommitFirst, didCommitSecond) = try await (firstWon, secondWon)
    precondition(didCommitFirst != didCommitSecond, "Only one writer may commit against a shared snapshot")
    let winner = try await MoneyRepository(fileURL: url).load()
    precondition(winner == (didCommitFirst ? [first] : [second]))
}

private func saveMoneySnapshot(_ operations: [MoneyOperation], to repository: MoneyRepository) async throws -> Bool {
    do {
        try await repository.save(operations)
        return true
    } catch MoneyLedgerError.snapshotChanged {
        return false
    }
}

private func moneyDay(_ year: Int, _ month: Int, _ day: Int) -> Day {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
    return Day(date, calendar: calendar)
}
