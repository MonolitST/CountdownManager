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
    let locale = Locale(identifier: "ru_RU")
    precondition(MoneyAmount.format(123_456, locale: locale).filter { !$0.isWhitespace } == "1234,56₽")

    let today = moneyDay(2026, 1, 3)
    let yearStart = MoneyPeriod.twelveMonths.firstDay(through: today)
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
    let oldEntry = try MoneyOperation(kind: .expense, day: moneyDay(2022, 3, 1), amount: 19)
    let operations = [expense, income, future, oldEntry]
    precondition(expense.note == "Бензин")
    let totals = MoneyTotals([expense, income])
    precondition(totals.expenses == 12_905 && totals.income == 30_000 && totals.balance == 17_095)
    let days = MoneyLedger.dayBuckets(operations, from: moneyDay(2025, 12, 31), through: today)
    precondition(days.map(\.day) == [moneyDay(2025, 12, 31), moneyDay(2026, 1, 1), moneyDay(2026, 1, 2), today])
    precondition(days.map { $0.totals.balance } == [-12_905, 0, 0, 30_000])
    let months = MoneyLedger.monthBuckets(operations, from: MoneyMonth(yearStart), through: today)
    precondition(months.count == 12 && months.last?.month == MoneyMonth(today))
    precondition(months[10].totals.expenses == 12_905 && months[11].totals == MoneyTotals([income]))
    let monthsForReports = MoneyLedger.availableMonths(operations, through: today)
    precondition(monthsForReports.count == 13 && monthsForReports.first == MoneyMonth(today))
    precondition(monthsForReports.last == MoneyMonth(oldEntry.day))
    print("PASS money amounts and periods: exact cents, numeric input, calendar boundaries and no future buckets")
    try testMoneySpendingPace()
}

private func testMoneySpendingPace() throws {
    let today = moneyDay(2026, 1, 3)
    let firstExpense = try MoneyOperation(kind: .expense, day: moneyDay(2025, 12, 27), amount: 7_000)
    let decemberExpense = try MoneyOperation(kind: .expense, day: moneyDay(2025, 12, 28), amount: 701)
    let januaryExpense = try MoneyOperation(kind: .expense, day: moneyDay(2026, 1, 2), amount: 2)
    let sameDayExpense = try MoneyOperation(kind: .expense, day: januaryExpense.day, amount: 1)
    let income = try MoneyOperation(kind: .income, day: moneyDay(2025, 12, 6), amount: 90_000)
    let tomorrow = moneyDay(2026, 1, 4)
    let future = try MoneyOperation(kind: .expense, day: tomorrow, amount: 999_999)
    let pace = MoneySpendingPace(operations: [future, januaryExpense, firstExpense, income, sameDayExpense, decemberExpense], today: today)

    precondition(pace.hasExpenses && pace.firstDay == moneyDay(2025, 12, 5))
    precondition(pace.maximumAverage == 1_101, "The maximum must be the combined trailing average, excluding income and future dates")
    let points = pace.points(from: moneyDay(2025, 12, 30), through: tomorrow)
    precondition(points.map(\.day) == [moneyDay(2025, 12, 30), moneyDay(2025, 12, 31), moneyDay(2026, 1, 1), januaryExpense.day, today])
    precondition(points.map(\.expenses) == [0, 0, 0, 3, 0])
    precondition(points.map(\.average) == [1_100, 1_100, 1_100, 1_101, 101],
                 "Only the current day and six previous civil days belong to the average, including zero days in the denominator")
    precondition(pace.point(on: today) == points.last && pace.point(on: tomorrow) == nil)
    precondition(pace.point(on: income.day)?.average == 0)
    precondition(pace.points(from: tomorrow, through: today).isEmpty)
    precondition(pace.points(from: tomorrow, through: tomorrow).isEmpty)
    precondition(pace.points(from: moneyDay(2020, 7, 1), through: income.day).map(\.day) == [pace.firstDay, income.day])

    let noExpenses = MoneySpendingPace(operations: [income, future], today: today)
    precondition(!noExpenses.hasExpenses && noExpenses.maximumAverage == 0)
    precondition(noExpenses.firstDay == pace.firstDay)
    precondition(noExpenses.point(on: today)?.average == 0)

    let olderDay = moneyDay(2020, 7, 1)
    let olderIncome = try MoneyOperation(kind: .income, day: olderDay, amount: 90_000)
    let incomeOnly = MoneySpendingPace(operations: [olderIncome], today: today)
    precondition(incomeOnly.firstDay == olderDay && !incomeOnly.hasExpenses)
    precondition(incomeOnly.point(on: olderDay)?.average == 0)
    let afterDeletion = MoneySpendingPace(operations: [], today: today)
    let selectedHistory = afterDeletion.including(olderDay)
    precondition(afterDeletion.point(on: olderDay) == nil, "The default range should still show the recent 30 days")
    precondition(selectedHistory.firstDay == olderDay && selectedHistory.point(on: olderDay)?.average == 0)
    precondition(selectedHistory.including(tomorrow).point(on: tomorrow) == nil)

    let firstDay = MoneyLedger.firstSupportedDay
    let secondDay = moneyDay(1, 1, 2)
    let oldest = try MoneyOperation(kind: .expense, day: firstDay, amount: 4)
    let boundary = MoneySpendingPace(operations: [oldest], today: secondDay)
    precondition(boundary.firstDay == firstDay)
    precondition(boundary.points(from: firstDay, through: secondDay).map(\.average) == [1, 1],
                 "The denominator stays seven even at the first supported day")

    let latest = moneyDay(9999, 12, 31)
    let latestExpense = try MoneyOperation(kind: .expense, day: latest, amount: 7_000)
    let sparse = MoneySpendingPace(operations: [latestExpense, oldest], today: latest)
    precondition(sparse.firstDay == firstDay && sparse.maximumAverage == 1_000)
    precondition(sparse.points(from: moneyDay(9999, 12, 30), through: latest).map(\.average) == [0, 1_000])
    print("PASS spending pace: seven calendar days, exact kopeck rounding, sparse history and bounded visible ranges")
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
