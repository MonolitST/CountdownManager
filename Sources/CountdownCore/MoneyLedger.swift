import Darwin
import Foundation

private let ledgerCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
}()

package enum MoneyLedgerError: Error, Equatable {
    case amount
    case note
    case date
    case duplicateOperation
    case unavailable
    case snapshotChanged
}

package struct MoneyOperation: Identifiable, Codable, Equatable, Sendable {
    package enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case expense, income

        package var id: Self { self }
    }

    package let id: UUID
    package let kind: Kind
    package let day: Day
    package let amount: Int64
    package let note: String

    package static let maximumNoteLength = ContentLimits.standard.moneyOperationNoteCharacters

    package init(id: UUID = UUID(), kind: Kind, day: Day, amount: Int64, note: String = "",
                 maximumNoteLength: Int = Self.maximumNoteLength) throws {
        try self.init(id: id, kind: kind, day: day, amount: amount, note: note, writeNoteLimit: maximumNoteLength)
    }

    private init(id: UUID, kind: Kind, day: Day, amount: Int64, note: String, writeNoteLimit: Int?) throws {
        guard (1...MoneyAmount.maximum).contains(amount) else { throw MoneyLedgerError.amount }
        guard (1...9999).contains(day.year) else { throw MoneyLedgerError.date }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let writeNoteLimit, trimmedNote.count > writeNoteLimit { throw MoneyLedgerError.note }
        self.id = id
        self.kind = kind
        self.day = day
        self.amount = amount
        self.note = trimmedNote
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, day, amount, note
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: fields.decode(UUID.self, forKey: .id),
            kind: fields.decode(Kind.self, forKey: .kind),
            day: fields.decode(Day.self, forKey: .day),
            amount: fields.decode(Int64.self, forKey: .amount),
            note: fields.decode(String.self, forKey: .note), writeNoteLimit: nil
        )
    }
}

package enum MoneyAmount {
    package static let maximum: Int64 = 999_999_999

    package static func permitsDraft(_ text: String) -> Bool {
        matches(text, pattern: #"\A[0-9 \u00a0\u202f]*(?:[.,][0-9]{0,2})?\z"#)
    }

    package static func parse(_ text: String) -> Int64? {
        guard let amount = parseMinorUnits(text), (1...maximum).contains(amount) else { return nil }
        return amount
    }

    package static func permitsBalanceDraft(_ text: String) -> Bool {
        permitsDraft(String(stripSign(text.trimmingCharacters(in: .whitespaces)).digits))
    }

    package static func parseBalance(_ text: String) -> Int64? {
        parseMinorUnits(text, signed: true)
    }

    private static func parseMinorUnits(_ text: String, signed: Bool = false) -> Int64? {
        var value = text.trimmingCharacters(in: .whitespaces)
        let sign = signed ? stripSign(value) : (negative: false, digits: value[...])
        value = String(sign.digits)
        if value.hasPrefix(".") || value.hasPrefix(",") { value = "0" + value }
        guard matches(value, pattern: #"\A(?:[0-9]+|[0-9]{1,3}(?:[ \u00a0\u202f][0-9]{3})+)(?:[.,][0-9]{1,2})?\z"#) else {
            return nil
        }
        let digits = value.filter { !$0.isWhitespace }
        let parts = digits.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard let whole = parts.first else { return nil }
        let fraction = parts.count == 1 ? "" : String(parts[1])
        let minorUnits = whole + fraction.padding(toLength: 2, withPad: "0", startingAt: 0)
        return Int64((sign.negative ? "-" : "") + minorUnits)
    }

    private static func stripSign(_ text: String) -> (negative: Bool, digits: Substring) {
        let negative = text.first == "-" || text.first == "−"
        return (negative, negative ? text.dropFirst() : text[...])
    }

    package static func format(_ minorUnits: Int64, locale: Locale) -> String {
        let fractionalDigits = minorUnits.isMultiple(of: 100) ? 0 : 2
        return formatCurrency(Decimal(minorUnits) / 100, fractionalDigits: fractionalDigits, locale: locale)
    }

    package static func formatBalance(_ minorUnits: Decimal, locale: Locale) -> String {
        var rubles = minorUnits / 100
        var whole = Decimal()
        NSDecimalRound(&whole, &rubles, 0, .down)
        return formatCurrency(rubles, fractionalDigits: rubles == whole ? 0 : 2, locale: locale)
    }

    private static func formatCurrency(_ rubles: Decimal, fractionalDigits: Int, locale: Locale) -> String {
        rubles.formatted(
            .currency(code: "RUB").precision(.fractionLength(fractionalDigits)).locale(locale)
        )
    }

    private static func matches(_ value: String, pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

package struct MoneyTotals: Equatable, Sendable {
    package private(set) var expenses: Int64 = 0
    package private(set) var income: Int64 = 0

    package var balance: Int64 { income - expenses }

    package init(_ operations: [MoneyOperation]) {
        for operation in operations { add(operation) }
    }

    fileprivate mutating func add(_ operation: MoneyOperation) {
        switch operation.kind {
        case .expense: expenses += operation.amount
        case .income: income += operation.amount
        }
    }
}

package struct MoneyMonth: Comparable, Hashable, Identifiable, Sendable {
    package let year: Int
    package let month: Int

    package var id: Self { self }
    package var firstDay: Day {
        // Valid Gregorian years and months used by Day always have a first day at UTC.
        let date = ledgerCalendar.date(from: DateComponents(year: year, month: month, day: 1))!
        return Day(date, calendar: ledgerCalendar)
    }

    package var lastDay: Day {
        let start = firstDay.date(calendar: ledgerCalendar)
        let last = ledgerCalendar.range(of: .day, in: .month, for: start)!.upperBound - 1
        let date = ledgerCalendar.date(from: DateComponents(year: year, month: month, day: last))!
        return Day(date, calendar: ledgerCalendar)
    }

    package init(_ day: Day) {
        self.init(year: day.year, month: day.month)
    }

    fileprivate init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    package func contains(_ day: Day) -> Bool {
        year == day.year && month == day.month
    }

    package func adding(_ months: Int) -> MoneyMonth? {
        let (position, overflow) = ((year - 1) * 12 + month - 1).addingReportingOverflow(months)
        guard !overflow, (0..<(9999 * 12)).contains(position) else { return nil }
        return MoneyMonth(year: position / 12 + 1, month: position % 12 + 1)
    }

    package static func < (lhs: MoneyMonth, rhs: MoneyMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

package enum MoneyPeriod: String, CaseIterable, Identifiable, Sendable {
    case today, sevenDays, thirtyDays, threeMonths, sixMonths, twelveMonths, all

    package var id: Self { self }

    package var usesMonthlyBuckets: Bool {
        switch self {
        case .today, .sevenDays, .thirtyDays: false
        case .threeMonths, .sixMonths, .twelveMonths, .all: true
        }
    }

    package func firstDay(through today: Day, operations: [MoneyOperation] = []) -> Day {
        switch self {
        case .today: today
        case .sevenDays: MoneyLedger.adjacentDay(today, by: -6) ?? MoneyLedger.firstSupportedDay
        case .thirtyDays: MoneyLedger.adjacentDay(today, by: -29) ?? MoneyLedger.firstSupportedDay
        case .threeMonths: MoneyMonth(today).adding(-2)?.firstDay ?? MoneyLedger.firstSupportedDay
        case .sixMonths: MoneyMonth(today).adding(-5)?.firstDay ?? MoneyLedger.firstSupportedDay
        case .twelveMonths: MoneyMonth(today).adding(-11)?.firstDay ?? MoneyLedger.firstSupportedDay
        case .all: MoneyMonth(operations.lazy.map(\.day).filter { $0 <= today }.min() ?? today).firstDay
        }
    }
}

package enum MoneyLedger {
    package static let firstSupportedDay = MoneyMonth(year: 1, month: 1).firstDay

    package static var civilCalendar: Calendar { ledgerCalendar }

    package static func adjacentDay(_ day: Day, by offset: Int) -> Day? {
        guard let date = ledgerCalendar.date(byAdding: .day, value: offset, to: day.date(calendar: ledgerCalendar)),
              ledgerCalendar.component(.era, from: date) == 1,
              (1...9999).contains(ledgerCalendar.component(.year, from: date)) else { return nil }
        return Day(date, calendar: ledgerCalendar)
    }

    package static func dayBuckets(
        _ operations: [MoneyOperation],
        from first: Day,
        through last: Day
    ) -> [(day: Day, totals: MoneyTotals)] {
        guard first <= last else { return [] }
        let count = last.days(from: first, calendar: ledgerCalendar) + 1
        var totals: [Day: MoneyTotals] = [:]
        for operation in operations where first <= operation.day && operation.day <= last {
            totals[operation.day, default: MoneyTotals([])].add(operation)
        }
        return (0..<count).compactMap { offset in
            adjacentDay(first, by: offset).map { ($0, totals[$0] ?? MoneyTotals([])) }
        }
    }

    package static func monthBuckets(
        _ operations: [MoneyOperation],
        from first: MoneyMonth,
        through today: Day
    ) -> [(month: MoneyMonth, totals: MoneyTotals)] {
        let last = MoneyMonth(today)
        guard first <= last else { return [] }
        let start = first.firstDay
        var totals: [MoneyMonth: MoneyTotals] = [:]
        for operation in operations where start <= operation.day && operation.day <= today {
            totals[MoneyMonth(operation.day), default: MoneyTotals([])].add(operation)
        }
        var result: [(MoneyMonth, MoneyTotals)] = []
        var next: MoneyMonth? = first
        while let month = next, month <= last {
            result.append((month, totals[month] ?? MoneyTotals([])))
            next = month.adding(1)
        }
        return result
    }

    package static func availableMonths(_ operations: [MoneyOperation], through today: Day) -> [MoneyMonth] {
        let current = MoneyMonth(today)
        var months = Set((0..<12).compactMap { current.adding(-$0) })
        for operation in operations where operation.day <= today {
            months.insert(MoneyMonth(operation.day))
        }
        return months.sorted(by: >)
    }
}

package struct MoneyJournal: Sendable {
    package let operations: [MoneyOperation]
    package let currentBalance: Decimal?

    package init(operations: [MoneyOperation] = [], currentBalance: Decimal? = nil) {
        self.operations = operations
        self.currentBalance = currentBalance
    }
}

private struct MoneyBalanceCheckpoint: Codable {
    let amount: Int64
    let day: Day
    let reconciledOperationIDs: [UUID]

    func balance(for operations: [MoneyOperation]) -> Decimal {
        let reconciled = Set(reconciledOperationIDs)
        // Aggregate minor units exactly, including totals outside the range of a single stored amount.
        var total = Decimal(amount)
        for operation in operations where operation.day >= day && !reconciled.contains(operation.id) {
            let amount = Decimal(operation.amount)
            switch operation.kind {
            case .expense: total -= amount
            case .income: total += amount
            }
        }
        return total
    }
}

package actor MoneyRepository {
    private struct Snapshot: Equatable {
        var operations: Data?
        var balance: Data?
    }

    private struct LoadedJournal {
        var files: Snapshot
        var operationIDs: [UUID]
        var checkpoint: MoneyBalanceCheckpoint?
    }

    private let fileURL: URL
    private let balanceURL: URL
    private var durable: LoadedJournal?

    package init(fileURL: URL) {
        self.fileURL = fileURL
        let name = fileURL.deletingPathExtension().lastPathComponent
        balanceURL = fileURL.deletingLastPathComponent().appendingPathComponent("\(name)-balance.json")
    }

    package func load() throws -> [MoneyOperation] {
        try loadJournal().operations
    }

    package func loadJournal() throws -> MoneyJournal {
        durable = nil
        let files = try readLockedSnapshot()
        let operations = try files.operations.map { try JSONDecoder().decode([MoneyOperation].self, from: $0) } ?? []
        let ids = try validatedIDs(operations)
        let checkpoint = try files.balance.map { try JSONDecoder().decode(MoneyBalanceCheckpoint.self, from: $0) }
        let currentBalance = checkpoint?.balance(for: operations)
        durable = LoadedJournal(files: files, operationIDs: ids, checkpoint: checkpoint)
        return MoneyJournal(operations: operations, currentBalance: currentBalance)
    }

    @discardableResult
    package func save(_ operations: [MoneyOperation]) throws -> Decimal? {
        guard var saved = durable else { throw MoneyLedgerError.unavailable }
        let ids = try validatedIDs(operations)
        let currentBalance = saved.checkpoint?.balance(for: operations)
        let data = try makeEncoder().encode(operations)
        try replaceFile(at: fileURL, with: data, replacing: saved.files)
        saved.files.operations = data
        saved.operationIDs = ids
        durable = saved
        return currentBalance
    }

    package func saveBalance(_ amount: Int64, on day: Day) throws {
        guard var saved = durable else { throw MoneyLedgerError.unavailable }
        guard (1...9999).contains(day.year) else { throw MoneyLedgerError.date }
        // Every saved entry predates reconciliation, even if its recorded date is corrected later.
        let checkpoint = MoneyBalanceCheckpoint(amount: amount, day: day, reconciledOperationIDs: saved.operationIDs)
        let data = try makeEncoder().encode(checkpoint)
        try replaceFile(at: balanceURL, with: data, replacing: saved.files)
        saved.files.balance = data
        saved.checkpoint = checkpoint
        durable = saved
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private func readLockedSnapshot() throws -> Snapshot {
        let directory = fileURL.deletingLastPathComponent()
        let descriptor: Int32
        do {
            descriptor = try lock(directory, mode: LOCK_SH)
        } catch let error as POSIXError where error.code == .ENOENT {
            return Snapshot()
        }
        defer { close(descriptor) }
        return try currentSnapshot()
    }

    private func replaceFile(at destination: URL, with data: Data, replacing expected: Snapshot) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let directoryDescriptor = try lock(directory, mode: LOCK_EX)
        defer { close(directoryDescriptor) }

        let current: Snapshot
        do {
            current = try currentSnapshot()
        } catch {
            durable = nil
            throw MoneyLedgerError.unavailable
        }
        guard current == expected else {
            durable = nil
            throw MoneyLedgerError.snapshotChanged
        }
        // Each logical write replaces only one file, with the other file locked at its reviewed revision.
        try data.write(to: destination, options: .atomic)
    }

    private func lock(_ directory: URL, mode: Int32) throws -> Int32 {
        // An atomic replacement changes the file inode. Cooperating writers lock the
        // containing directory instead, without creating a separate lock file.
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        while flock(descriptor, mode) != 0 {
            let failure = errno
            if failure == EINTR { continue }
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        return descriptor
    }

    private func validatedIDs(_ operations: [MoneyOperation]) throws -> [UUID] {
        let ids = operations.map(\.id)
        guard Set(ids).count == ids.count else { throw MoneyLedgerError.duplicateOperation }
        return ids
    }

    private func currentSnapshot() throws -> Snapshot {
        try Snapshot(operations: currentBytes(at: fileURL), balance: currentBytes(at: balanceURL))
    }

    private func currentBytes(at fileURL: URL) throws -> Data? {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw MoneyLedgerError.unavailable }
        return try Data(contentsOf: fileURL)
    }
}
