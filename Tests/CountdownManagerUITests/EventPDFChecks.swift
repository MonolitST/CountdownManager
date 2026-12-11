import CountdownCore
import CountdownManagerUI
import Foundation
import PDFKit

@MainActor
func testEventPDF(in directory: URL) async throws {
    let previousLanguage = AppText.language
    AppText.setLanguage(.russian)
    defer { AppText.setLanguage(previousLanguage) }
    let calendar = Calendar(identifier: .gregorian)
    let date = Day(try checkedEventPDF(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12))), calendar: calendar)
    let complete = try Subtask(text: "Купить билеты", isCompleted: true)
    let formatted = try Subtask(text: "Отправить\tпозже\nПродолжение")
    let longWord = String(repeating: "я", count: 200) + "ю"
    let incomplete = try Subtask(text: "Первая задача \(longWord)", limits: ContentLimits(subtaskTextCharacters: 300))
    let items = try (1...135).map { index in
        try Subtask(text: "Задание \(index): полное описание.")
    }
    let title = "Поездка / маршрут: выходные"
    let note = "Первая строка заметки.\nПоследняя строка заметки."
    var event = Countdown(title: title, note: note, date: date, emoji: "", subtasks: [complete, formatted, incomplete] + items)
    let pdf = EventPDF(event: event)
    event.title = "Другая поездка"
    let document = try checkedEventPDF(PDFDocument(data: pdf.render()))
    let text = try checkedEventPDF(document.string)
    let compact = text.filter { !$0.isWhitespace }
    precondition(document.pageCount > 1)
    precondition(compact.contains(title.filter { !$0.isWhitespace }), "The complete title must survive line wraps")
    precondition(text.contains(humanDateLabel(date)) && !text.contains(event.title), "Use the event snapshot's civil date and title")
    precondition(text.contains("Первая строка заметки.") && text.contains("Последняя строка заметки."))
    precondition(compact.contains(longWord), "Long checklist text must wrap without dropping characters")
    precondition(text.contains("☐") && text.contains("☑"), "Each checklist state must remain visible in extracted PDF text")
    let firstPage = try checkedEventPDF(document.page(at: 0))
    func firstPageBounds(_ word: String) throws -> CGRect {
        let selection = try checkedEventPDF(document.findString(word).first)
        let bounds = selection.bounds(for: firstPage)
        precondition(!bounds.isEmpty, "Expected \(word) on the first page")
        return bounds
    }
    let lineStart = try firstPageBounds("Отправить")
    let afterTab = try firstPageBounds("позже")
    let continuation = try firstPageBounds("Продолжение")
    precondition(afterTab.minX > lineStart.maxX + 2, "A saved tab must visibly separate the words")
    precondition(abs(lineStart.minX - continuation.minX) < 2, "Multiline task text must align after the checkbox")
    let first = try checkedEventPDF(text.range(of: "Первая задача")?.lowerBound)
    let last = try checkedEventPDF(text.range(of: "Задание 135:")?.lowerBound)
    let finished = try checkedEventPDF(text.range(of: "Купить билеты")?.lowerBound)
    precondition(first < last && last < finished, "Match the checklist order in the app")
    for index in 1...135 {
        precondition(text.components(separatedBy: "Задание \(index):").count == 2,
                     "Checklist row \(index) must appear exactly once")
    }
    precondition(pdf.filename == "2026-12-12 — Поездка маршрут выходные.pdf")
    let oversized = EventPDF(event: Countdown(title: String(repeating: "界", count: 200), date: date, emoji: ""))
    precondition(oversized.filename.utf8.count < 255)

    AppText.setLanguage(.english)
    let empty = EventPDF(event: Countdown(title: "Trip", date: date, emoji: ""))
    let emptyDocument = try checkedEventPDF(PDFDocument(data: empty.render()))
    let emptyText = try checkedEventPDF(emptyDocument.string)
    precondition(emptyDocument.pageCount == 1 && emptyText.contains(humanDateLabel(date)) && !emptyText.contains("Subtasks"))

    let writer = EventPDFFileWriter()
    let destination = directory.appendingPathComponent(pdf.filename)
    do {
        try await writer.write(pdf, to: destination)
        preconditionFailure("A missing destination directory must produce a write error")
    } catch {
        precondition(!FileManager.default.fileExists(atPath: destination.path))
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try await writer.write(pdf, to: destination)
    precondition(PDFDocument(url: destination)?.string == text)
    try await writer.write(empty, to: destination)
    precondition(PDFDocument(url: destination)?.string == emptyText)
    print("PASS event PDF: snapshot, complete wrapped checklist in display order, pagination, localization, write failure and retry")
}

private func checkedEventPDF<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}
