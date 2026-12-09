package enum MoneyHistoryRange: String, CaseIterable, Identifiable {
    case threeMonths, sixMonths, twelveMonths, all

    package var id: Self { self }

    package func firstMonth(from earliest: MoneyMonth, through latest: MoneyMonth) -> MoneyMonth {
        guard earliest < latest else { return latest }
        switch self {
        case .threeMonths: return max(earliest, latest.adding(-2) ?? earliest)
        case .sixMonths: return max(earliest, latest.adding(-5) ?? earliest)
        case .twelveMonths: return max(earliest, latest.adding(-11) ?? earliest)
        case .all: return earliest
        }
    }
}

package struct MoneyMonthlyHistory {
    package struct Point {
        package let month: MoneyMonth
        package let totals: MoneyTotals
    }

    package let points: [Point]

    package init(operations: [MoneyOperation], today: Day, range: MoneyHistoryRange, revealing month: MoneyMonth? = nil) {
        let current = MoneyMonth(today)
        let firstSavedMonth = MoneyMonth(MoneyPeriod.all.firstDay(through: today, operations: operations))
        let earliest = min(firstSavedMonth, month ?? firstSavedMonth)
        let first = range.firstMonth(from: earliest, through: current)
        points = MoneyLedger.monthBuckets(operations, from: first, through: today).map {
            Point(month: $0.month, totals: $0.totals)
        }
    }
}
