import CountdownCore
import CountdownManagerUI
import Foundation

func testMoneyOperationSearch() throws {
    let calendar = MoneyLedger.civilCalendar
    guard let recentDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6)),
          let oldDate = calendar.date(from: DateComponents(year: 2022, month: 2, day: 1)) else {
        preconditionFailure("Invalid dates for Money search fixtures")
    }
    let current = Day(recentDate, calendar: calendar)
    let historical = Day(oldDate, calendar: calendar)
    let income = try MoneyOperation(kind: .income, day: current, amount: 350_050)
    let expense = try MoneyOperation(kind: .expense, day: historical, amount: 350_050, note: "Шиномонтаж · Слёт")
    let nearby = try MoneyOperation(kind: .expense, day: current, amount: 350_051)
    let reference = try MoneyOperation(kind: .income, day: historical, amount: 72, note: "Заказ 3500 / сверка -3500.5")
    let whole = try MoneyOperation(kind: .expense, day: current, amount: 350_000)
    let small = try MoneyOperation(kind: .expense, day: current, amount: 50_000)
    let operations = [expense, nearby, income, reference, whole, small]
    let english = AppLanguage.english.locale

    func matches(_ query: String, kind: MoneyOperation.Kind? = nil, locale: Locale = AppLanguage.russian.locale) -> [MoneyOperation] {
        MoneyOperationSearch(query, locale: locale).matches(in: operations, kind: kind)
    }

    precondition(!MoneyOperationSearch(" \n\t").isActive && matches(" \n\t").isEmpty)
    precondition(MoneyOperationSearch(" шинО ").isActive && matches(" шинО ") == [expense], "Search the entire journal by partial label")
    precondition(matches("СЛЁТ") == [expense] && matches("шиномонтаж", kind: .income).isEmpty)
    precondition(matches("3500") == [reference, whole], "A number can match a label or an exact amount")
    precondition(matches("3500,50") == [expense, income], "Exact minor units, including an unlabelled operation, in journal order")
    precondition(matches("3 500.5", kind: .income) == [income])
    precondition(matches("3\u{202F}500,50\u{00A0}₽", kind: .expense) == [expense])
    precondition(matches("−3\u{00A0}500,50 ₽") == [expense])
    precondition(matches("-3500.5") == [expense, reference] && matches("-3500.5", kind: .income) == [reference],
                 "A signed amount restricts amount matches while the original query still matches descriptions")
    precondition(matches("+3500,50") == [income] && matches("+3500,50", kind: .expense).isEmpty)
    precondition(matches("+RUB\u{00A0}3,500.50", locale: english) == [income])
    precondition(matches("3,500", locale: english) == [whole] && matches("3,500").isEmpty)
    precondition(matches(",500", locale: english).isEmpty && matches("3500,", locale: english).isEmpty
                 && matches("3,500,", locale: english).isEmpty, "A malformed separator is not a grouped amount")
    precondition(matches("35 00,50").isEmpty && matches("3500,500").isEmpty)
    precondition(matches("несуществующая операция").isEmpty && matches("3500,50 ₽ ₽").isEmpty)
    print("PASS Money search: archived and unlabelled rows, exact cents, localized input, type scope and journal order")
}
