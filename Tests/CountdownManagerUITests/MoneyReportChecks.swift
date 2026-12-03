import CountdownCore
import CountdownManagerUI
import Foundation
import PDFKit

@MainActor
func testMoneyMonthlyReport(in directory: URL) throws {
    let previousLanguage = AppText.language
    AppText.setLanguage(.russian)
    defer { AppText.setLanguage(previousLanguage) }
    let locale = AppLanguage.russian.locale
    let today = try reportDay(year: 2026, month: 12, day: 3)
    let first = try reportDay(year: 2026, month: 12, day: 1)
    let future = try reportDay(year: 2026, month: 12, day: 4)
    let previousMonth = try reportDay(year: 2026, month: 11, day: 30)
    let month = MoneyMonth(today)
    let rolledBack = MoneyMonthlyReport(month: month, today: previousMonth, operations: [])
    precondition(rolledBack.month == MoneyMonth(previousMonth) && rolledBack.through == previousMonth)
    let datedExpenses = try (1...52).map { index in
        try MoneyOperation(kind: .expense, day: today, amount: 123, note: "Расход номер \(index).")
    }
    let longNote = String(repeating: "я", count: 79) + "ю"
    let income = try MoneyOperation(kind: .income, day: first, amount: 99_999_999, note: longNote)
    let outliers = try [
        MoneyOperation(kind: .income, day: future, amount: 111, note: "Исключить будущую дату"),
        MoneyOperation(kind: .expense, day: previousMonth, amount: 222, note: "Исключить другой месяц")
    ]
    let report = MoneyMonthlyReport(month: month, today: today, operations: outliers + datedExpenses + [income])
    precondition(report.through == today && report.operations == [income] + datedExpenses)
    precondition(report.totals.expenses == 6396 && report.totals.income == 99_999_999 && report.totals.balance == 99_993_603)

    let data = try MoneyReportPDF(report: report, locale: locale).render()
    let pdf = try requirePDF(PDFDocument(data: data))
    precondition(pdf.pageCount > 1)
    var content = ""
    for index in 0..<pdf.pageCount {
        let page = try requirePDF(pdf.page(at: index))
        let text = try requirePDF(page.string)
        precondition(text.contains("Дата") && text.contains("Операция") && text.contains("Сумма"))
        let bounds = page.bounds(for: .mediaBox)
        precondition(abs(bounds.width - 595.28) < 0.1 && abs(bounds.height - 841.89) < 0.1)
        content += text
    }
    precondition(content.contains("Отчёт за месяц") && content.contains("Разница за месяц"))
    precondition(content.contains("₽") && content.contains("63,96"))
    precondition(!content.contains("00:00"))
    precondition(content.filter { !$0.isWhitespace }.contains(longNote))
    precondition(!content.contains("Исключить"))
    for index in 1...52 {
        precondition(content.components(separatedBy: "Расход номер \(index).").count == 2)
    }
    let multiline = try MoneyOperation(kind: .expense, day: first, amount: 100,
        note: "BEGIN" + String(repeating: "\u{2028}", count: 72) + "END")
    let multilineReport = MoneyMonthlyReport(month: month, today: today, operations: [multiline])
    let multilineData = try MoneyReportPDF(report: multilineReport, locale: locale).render()
    let multilineText = try requirePDF(PDFDocument(data: multilineData)?.string)
    precondition(multilineText.contains("BEGIN END"), "Line breaks in a valid label must not truncate the exported operation")

    let emptyMonth = try requirePDF(month.adding(-1))
    let empty = MoneyMonthlyReport(month: emptyMonth, today: today, operations: [])
    precondition(empty.through == previousMonth)
    let emptyData = try MoneyReportPDF(report: empty, locale: locale).render()
    let emptyPDF = try requirePDF(PDFDocument(data: emptyData))
    let emptyText = try requirePDF(emptyPDF.page(at: 0)?.string)
    precondition(emptyPDF.pageCount == 1 && emptyText.contains("За этот месяц операций нет."))

    AppText.setLanguage(.english)
    let englishData = try MoneyReportPDF(report: empty, locale: AppLanguage.english.locale).render()
    let englishPDF = try requirePDF(PDFDocument(data: englishData))
    let englishText = try requirePDF(englishPDF.page(at: 0)?.string)
    precondition(englishPDF.pageCount == 1 && englishText.contains("No transactions this month."))

    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let destination = directory.appendingPathComponent("MoneyReport-Test.pdf")
    try data.write(to: destination, options: .atomic)
    let reopened = try requirePDF(PDFDocument(url: destination))
    precondition(reopened.pageCount == pdf.pageCount)
    print("PASS money reports: calendar boundaries, exact amounts, Cyrillic, row wrapping and repeated page headings")
}

private func reportDay(year: Int, month: Int, day: Int) throws -> Day {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let date = try requirePDF(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    return Day(date, calendar: calendar)
}

private func requirePDF<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}
