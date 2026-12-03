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

    package static let maximumNoteLength = 80

    package init(id: UUID = UUID(), kind: Kind, day: Day, amount: Int64, note: String = "") throws {
        guard (1...MoneyAmount.maximum).contains(amount) else { throw MoneyLedgerError.amount }
        guard (1...9999).contains(day.year) else { throw MoneyLedgerError.date }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedNote.count <= Self.maximumNoteLength else { throw MoneyLedgerError.note }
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
            note: fields.decode(String.self, forKey: .note)
        )
    }
}

package enum MoneyAmount {
    package static let maximum: Int64 = 999_999_999

    package static func permitsDraft(_ text: String) -> Bool {
        matches(text, pattern: #"\A[0-9 \u00a0\u202f]*(?:[.,][0-9]{0,2})?\z"#)
    }

    package static func parse(_ text: String) -> Int64? {
        var value = text.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix(".") || value.hasPrefix(",") { value = "0" + value }
        guard matches(value, pattern: #"\A(?:[0-9]+|[0-9]{1,3}(?:[ \u00a0\u202f][0-9]{3})+)(?:[.,][0-9]{1,2})?\z"#) else {
            return nil
        }
        let digits = value.filter { !$0.isWhitespace }
        let parts = digits.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard let whole = parts.first, let rubles = Int64(whole), rubles <= maximum / 100 else { return nil }
        let fraction = parts.count == 1 ? "" : String(parts[1])
        guard let kopecks = Int64(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) else { return nil }
        let total = rubles * 100 + kopecks
        return (1...maximum).contains(total) ? total : nil
    }

    package static func format(_ minorUnits: Int64, locale: Locale) -> String {
        let fractionalDigits = minorUnits.isMultiple(of: 100) ? 0 : 2
        return (Decimal(minorUnits) / 100).formatted(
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
    case today, sevenDays, thirtyDays, twelveMonths

    package var id: Self { self }

    package func firstDay(through today: Day) -> Day {
        switch self {
        case .today: today
        case .sevenDays: MoneyLedger.adjacentDay(today, by: -6) ?? MoneyLedger.firstSupportedDay
        case .thirtyDays: MoneyLedger.adjacentDay(today, by: -29) ?? MoneyLedger.firstSupportedDay
        case .twelveMonths: MoneyMonth(today).adding(-11)?.firstDay ?? MoneyLedger.firstSupportedDay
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
        var totals = Array(repeating: MoneyTotals([]), count: count)
        for operation in operations where first <= operation.day && operation.day <= last {
            let index = operation.day.days(from: first, calendar: ledgerCalendar)
            totals[index].add(operation)
        }
        return totals.enumerated().compactMap { offset, value in
            adjacentDay(first, by: offset).map { ($0, value) }
        }
    }

    package static func monthBuckets(
        _ operations: [MoneyOperation],
        from first: MoneyMonth,
        through today: Day
    ) -> [(month: MoneyMonth, totals: MoneyTotals)] {
        let last = MoneyMonth(today)
        guard first <= last else { return [] }
        var totals: [MoneyMonth: MoneyTotals] = [:]
        for operation in operations where first.firstDay <= operation.day && operation.day <= today {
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

package actor MoneyRepository {
    private let fileURL: URL
    private var loaded = false
    private var durableBytes: Data?

    package init(fileURL: URL) {
        self.fileURL = fileURL
    }

    package func load() throws -> [MoneyOperation] {
        loaded = false
        let bytes = try currentBytes()
        let operations = try bytes.map { try JSONDecoder().decode([MoneyOperation].self, from: $0) } ?? []
        try validateIdentities(operations)
        durableBytes = bytes
        loaded = true
        return operations
    }

    package func save(_ operations: [MoneyOperation]) throws {
        guard loaded else { throw MoneyLedgerError.unavailable }
        try validateIdentities(operations)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(operations)
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let directoryDescriptor = try lock(directory)
        defer { close(directoryDescriptor) }

        let current: Data?
        do {
            current = try currentBytes()
        } catch {
            loaded = false
            throw MoneyLedgerError.unavailable
        }
        guard current == durableBytes else {
            loaded = false
            throw MoneyLedgerError.snapshotChanged
        }
        try data.write(to: fileURL, options: .atomic)
        durableBytes = data
    }

    private func lock(_ directory: URL) throws -> Int32 {
        // An atomic replacement changes the file inode. Cooperating writers lock the
        // containing directory instead, without creating a separate lock file.
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        while flock(descriptor, LOCK_EX) != 0 {
            let failure = errno
            if failure == EINTR { continue }
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        return descriptor
    }

    private func validateIdentities(_ operations: [MoneyOperation]) throws {
        guard Set(operations.map(\.id)).count == operations.count else { throw MoneyLedgerError.duplicateOperation }
    }

    private func currentBytes() throws -> Data? {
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
