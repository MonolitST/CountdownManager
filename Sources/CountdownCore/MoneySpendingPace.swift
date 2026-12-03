package struct MoneySpendingPace: Equatable {
    package struct Point: Equatable {
        package let day: Day
        package let expenses: Int64
        package let average: Int64
    }

    package let today: Day
    package private(set) var firstDay: Day
    package let hasExpenses: Bool
    package let maximumAverage: Int64

    private static let windowLength = 7
    private let dailyExpenses: [Int: Int64]

    package init(operations: [MoneyOperation], today: Day) {
        var first = MoneyPeriod.thirtyDays.firstDay(through: today)
        var expenses: [Int: Int64] = [:]
        for operation in operations where operation.day <= today {
            first = min(first, operation.day)
            if operation.kind == .expense {
                expenses[Self.dayIndex(operation.day), default: 0] += operation.amount
            }
        }

        self.today = today
        firstDay = first
        dailyExpenses = expenses
        hasExpenses = !expenses.isEmpty
        // A trailing sum can only increase on a day with an expense.
        maximumAverage = expenses.keys.lazy.map { Self.average(endingAt: $0, expenses: expenses) }.max() ?? 0
    }

    /// Extends the visible history to a day requested by the shared date inspector.
    package func including(_ day: Day) -> Self {
        guard day < firstDay else { return self }
        var history = self
        history.firstDay = max(day, MoneyLedger.firstSupportedDay)
        return history
    }

    package func point(on day: Day) -> Point? {
        guard firstDay <= day, day <= today else { return nil }
        return point(on: day, index: Self.dayIndex(day))
    }

    /// Materializes only the requested visible range, clipped to the history bounds.
    package func points(from first: Day, through last: Day) -> [Point] {
        let start = max(first, firstDay)
        let end = min(last, today)
        guard start <= end else { return [] }
        let startIndex = Self.dayIndex(start)
        let endIndex = Self.dayIndex(end)
        return (0...(endIndex - startIndex)).compactMap { offset in
            MoneyLedger.adjacentDay(start, by: offset).map { point(on: $0, index: startIndex + offset) }
        }
    }

    private func point(on day: Day, index: Int) -> Point {
        Point(day: day, expenses: dailyExpenses[index, default: 0],
              average: Self.average(endingAt: index, expenses: dailyExpenses))
    }

    private static func dayIndex(_ day: Day) -> Int {
        day.days(from: MoneyLedger.firstSupportedDay, calendar: MoneyLedger.civilCalendar)
    }

    private static func average(endingAt index: Int, expenses: [Int: Int64]) -> Int64 {
        let first = index - (windowLength - 1)
        let total = (first...index).reduce(Int64(0)) { $0 + expenses[$1, default: 0] }
        let divisor = Int64(windowLength)
        let (whole, remainder) = total.quotientAndRemainder(dividingBy: divisor)
        return whole + (remainder > divisor / 2 ? 1 : 0)
    }
}
