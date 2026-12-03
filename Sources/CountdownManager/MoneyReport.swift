import AppKit
import CoreText
import CountdownCore
import SwiftUI
import UniformTypeIdentifiers

package struct MoneyMonthlyReport: Sendable {
    package let month: MoneyMonth
    package let through: Day
    package let operations: [MoneyOperation]
    package let totals: MoneyTotals

    package init(month: MoneyMonth, today: Day, operations: [MoneyOperation]) {
        let selected = min(month, MoneyMonth(today))
        self.month = selected
        let endDay = min(selected.lastDay, today)
        through = endDay
        self.operations = operations.filter { selected.contains($0.day) && $0.day <= endDay }
            .sorted { $0.day < $1.day }
        totals = MoneyTotals(self.operations)
    }

    fileprivate var filename: String {
        let day = month.firstDay
        return String(format: "Countdown-Report-%04d-%02d.pdf", day.year, day.month)
    }

    fileprivate func rangeLabel(locale: Locale) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = Self.reportCalendar
        formatter.timeZone = Self.reportCalendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: month.firstDay.date(calendar: Self.reportCalendar),
                                to: through.date(calendar: Self.reportCalendar))
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
    }

    fileprivate static func monthLabel(_ month: MoneyMonth, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = reportCalendar
        formatter.timeZone = reportCalendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("LLLL y")
        return formatter.string(from: month.firstDay.date(calendar: reportCalendar))
    }

    fileprivate static var reportCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? Day.calendar.timeZone
        return calendar
    }
}

@MainActor
struct MoneyReportView: View {
    @ObservedObject var store: MoneyStore
    let today: Day
    let close: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @State private var month: MoneyMonth
    @State private var isSaving = false
    @State private var saveFailed = false

    init(store: MoneyStore, selectedDay: Day, today: Day, close: @escaping () -> Void) {
        self.store = store
        self.today = today
        self.close = close
        _month = State(initialValue: MoneyMonth(min(selectedDay, today)))
    }

    private var months: [MoneyMonth] {
        let available = MoneyLedger.availableMonths(store.operations, through: today)
        guard !available.contains(selectedMonth) else { return available }
        return (available + [selectedMonth]).sorted(by: >)
    }

    private var selectedMonth: MoneyMonth { min(month, MoneyMonth(today)) }

    var body: some View {
        let report = MoneyMonthlyReport(month: selectedMonth, today: today, operations: store.operations)
        VStack(alignment: .leading, spacing: 0) {
            Text(AppText.string("money.report.title"))
                .font(.custom("Georgia", size: 21))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
                .padding(.horizontal, 16)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Picker(AppText.string("money.report.month"), selection: Binding(get: { selectedMonth }, set: { month = $0 })) {
                    ForEach(months) { option in
                        Text(MoneyMonthlyReport.monthLabel(option, locale: locale)).tag(option)
                    }
                }
                .accessibilityIdentifier("money.report.month")
                .disabled(isSaving)
                Text(AppText.string("money.report.summary", report.rangeLabel(locale: locale), countLabel(report.operations.count)))
                    .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
                if report.operations.isEmpty, !store.isLoading, !store.isUnavailable {
                    Text(AppText.string("money.report.empty"))
                        .foregroundStyle(AuroraInstrument.secondaryInk(for: colorScheme))
                }
                if saveFailed {
                    Text(AppText.string("money.report.failed"))
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("money.report.error")
                } else if store.isUnavailable, let error = store.error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .padding(16)
            Divider()
            HStack {
                if isSaving { ProgressView().controlSize(.small) }
                Spacer()
                Button(AppText.string("common.cancel"), action: close)
                    .auroraSecondaryAction()
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("money.report.cancel")
                    .uiSmokeControl(id: "money.report.cancel", action: close)
                    .disabled(isSaving)
                Button(AppText.string("money.report.save")) { save(report) }
                    .auroraPrimaryAction()
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("money.report.save")
                    .uiSmokeControl(id: "money.report.save", action: { save(report) })
                    .disabled(isSaving || !store.canMutate)
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
        }
        .frame(width: 430)
        .onChange(of: month) { _ in saveFailed = false }
        .onChange(of: today) { _ in month = selectedMonth }
    }

    private func countLabel(_ count: Int) -> String {
        let noun: String
        switch AppText.pluralCategory(count) {
        case .one: noun = AppText.string("money.report.count.one")
        case .few: noun = AppText.string("money.report.count.few")
        case .many: noun = AppText.string("money.report.count.many")
        }
        return AppText.string("event.count.label", count.formatted(.number.locale(locale)), noun)
    }

    private func save(_ report: MoneyMonthlyReport) {
        guard !isSaving, store.canMutate else { return }
        guard let host = NSApp.keyWindow, host.isVisible, host.isSheet, host.attachedSheet == nil else {
            saveFailed = true
            return
        }
        isSaving = true
        saveFailed = false
        let pdf = MoneyReportPDF(report: report, locale: locale)
        let panel = NSSavePanel()
        panel.appearanceSource = host
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = report.filename
        panel.beginSheetModal(for: host) { response in
            panel.orderOut(nil)
            guard response == .OK, let destination = panel.url else {
                isSaving = false
                saveFailed = response != .cancel
                return
            }
            Task { @MainActor in
                defer { isSaving = false }
                do {
                    try await MoneyReportFileWriter().write(pdf, to: destination)
                    close()
                } catch {
                    saveFailed = true
                }
            }
        }
    }
}

private actor MoneyReportFileWriter {
    func write(_ pdf: MoneyReportPDF, to url: URL) throws {
        try pdf.render().write(to: url, options: .atomic)
    }
}

package struct MoneyReportPDF: Sendable {
    private let report: MoneyMonthlyReport
    private let locale: Locale
    private let labels = Labels()

    package init(report: MoneyMonthlyReport, locale: Locale) {
        self.report = report
        self.locale = locale
    }

    package func render() throws -> Data {
        let data = NSMutableData()
        var pageSize = Canvas.page
        let month = MoneyMonthlyReport.monthLabel(report.month, locale: locale)
        let metadata = [
            kCGPDFContextTitle: "\(labels.title) - \(month)",
            kCGPDFContextCreator: "Countdown Manager"
        ] as CFDictionary
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &pageSize, metadata) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let canvas = Canvas(context: context, month: month)
        var pageNumber = 1
        canvas.beginPage(first: true)
        drawSummary(on: canvas, month: month)
        if report.operations.isEmpty {
            canvas.text(labels.empty, x: 42, top: 224, width: 510, color: Canvas.secondary)
        } else {
            var top: CGFloat = 223
            canvas.tableHeader(labels.columns, at: top)
            top += 27
            let dates = shortDateFormatter()
            for operation in report.operations {
                let row = canvas.row(rowValues(operation, dates: dates))
                if top + row.height + 12 > 792 {
                    canvas.endPage(number: pageNumber)
                    pageNumber += 1
                    canvas.beginPage(first: false)
                    canvas.tableHeader(labels.columns, at: 75)
                    top = 102
                }
                canvas.draw(row, at: top)
                top += row.height + 12
            }
        }
        canvas.endPage(number: pageNumber)
        context.closePDF()
        return data as Data
    }

    private func drawSummary(on canvas: Canvas, month: String) {
        canvas.text(labels.title, x: 42, top: 64, width: 510, size: 25, bold: true)
        canvas.text(month, x: 42, top: 103, width: 510, size: 13)
        canvas.text(report.rangeLabel(locale: locale), x: 42, top: 121, width: 510, color: Canvas.secondary)
        let metrics = [(labels.expenses, report.totals.expenses), (labels.income, report.totals.income),
                       (labels.balance, report.totals.balance)]
        for (index, metric) in metrics.enumerated() {
            let x = 42 + CGFloat(index) * 171
            canvas.text(metric.0, x: x, top: 145, width: 160, color: Canvas.secondary)
            canvas.text(amount(metric.1, signed: index == 2), x: x, top: 161, width: 160, size: 16,
                        bold: true, color: index == 0 ? Canvas.accent : Canvas.ink)
        }
        canvas.text(labels.operations, x: 42, top: 201, width: 510, size: 13, bold: true)
    }

    private func shortDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = MoneyMonthlyReport.reportCalendar
        formatter.timeZone = MoneyMonthlyReport.reportCalendar.timeZone
        formatter.dateStyle = .short
        return formatter
    }

    private func rowValues(_ operation: MoneyOperation, dates: DateFormatter) -> [String] {
        let expense = operation.kind == .expense
        let kind = expense ? labels.expenseKind : labels.incomeKind
        let date = dates.string(from: operation.day.date(calendar: MoneyMonthlyReport.reportCalendar))
        let label = operation.note.split(whereSeparator: \.isNewline).joined(separator: " ")
        return [date, label.isEmpty ? kind : label, kind,
                amount(expense ? -operation.amount : operation.amount, signed: true)]
    }

    private func amount(_ cents: Int64, signed: Bool = false) -> String {
        let formatted = MoneyAmount.format(cents, locale: locale).replacingOccurrences(of: "−", with: "-")
        return signed && cents > 0 ? "+" + formatted : formatted
    }

    private struct Labels: Sendable {
        let title = AppText.string("money.report.title")
        let empty = AppText.string("money.report.empty")
        let expenses = AppText.string("money.spent")
        let income = AppText.string("money.received")
        let balance = AppText.string("money.report.balance")
        let operations = AppText.string("money.transactions")
        let expenseKind = AppText.string("money.expense")
        let incomeKind = AppText.string("money.income")
        let columns = [
            AppText.string("money.report.dateColumn"), AppText.string("money.report.descriptionColumn"),
            AppText.string("money.report.kindColumn"), AppText.string("money.amount")
        ]
    }
}

private struct Canvas {
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    static let ink = CGColor(red: 0.19, green: 0.15, blue: 0.13, alpha: 1)
    static let secondary = CGColor(red: 0.37, green: 0.32, blue: 0.29, alpha: 1)
    static let accent = CGColor(red: 0.65, green: 0.25, blue: 0.18, alpha: 1)
    private static let rule = CGColor(red: 0.89, green: 0.86, blue: 0.83, alpha: 1)

    let context: CGContext
    let month: String
    private let columnX: [CGFloat] = [42, 112, 376, 445]
    private let columnWidths: [CGFloat] = [62, 253, 63, 108]

    func beginPage(first: Bool) {
        context.beginPDFPage(nil)
        text(first ? "Countdown Manager" : month, x: 42, top: 42, width: 510,
             bold: first, color: first ? Self.accent : Self.secondary)
    }

    func endPage(number: Int) {
        text("Countdown Manager", x: 42, top: 809, width: 320, size: 8, color: Self.secondary)
        text(String(number), x: 445, top: 809, width: 108, size: 8, color: Self.secondary, alignment: .right)
        context.endPDFPage()
    }

    func tableHeader(_ columns: [String], at top: CGFloat) {
        line(at: top)
        for (index, label) in columns.enumerated() {
            text(label, x: columnX[index], top: top + 8, width: columnWidths[index], size: 9, bold: true,
                 color: Self.secondary, alignment: index == 3 ? .right : .left)
        }
        line(at: top + 22)
    }

    func row(_ values: [String]) -> Row {
        Row(cells: values.enumerated().map { index, value in
            makeText(value, width: columnWidths[index], size: 10, bold: false, color: Self.ink,
                     alignment: index == 3 ? .right : .left)
        })
    }

    func draw(_ row: Row, at top: CGFloat) {
        for (index, cell) in row.cells.enumerated() { draw(cell, x: columnX[index], top: top) }
        line(at: top + row.height + 6)
    }

    func text(_ value: String, x: CGFloat, top: CGFloat, width: CGFloat, size: CGFloat = 10, bold: Bool = false,
              color: CGColor = Self.ink, alignment: CTTextAlignment = .left) {
        draw(makeText(value, width: width, size: size, bold: bold, color: color, alignment: alignment), x: x, top: top)
    }

    private func makeText(_ value: String, width: CGFloat, size: CGFloat, bold: Bool, color: CGColor,
                          alignment: CTTextAlignment) -> TextBlock {
        let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
        var valueAlignment = alignment
        let paragraph = withUnsafePointer(to: &valueAlignment) { pointer in
            let setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: pointer)
            return CTParagraphStyleCreate([setting], 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
        ]
        let attributed = NSAttributedString(string: value, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let constraints = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(), nil, constraints, nil)
        return TextBlock(setter: framesetter, width: width, height: ceil(measured.height) + 2)
    }

    private func draw(_ text: TextBlock, x: CGFloat, top: CGFloat) {
        let rect = CGRect(x: x, y: Self.page.height - top - text.height, width: text.width, height: text.height)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(text.setter, CFRange(), path, nil)
        CTFrameDraw(frame, context)
    }

    private func line(at top: CGFloat) {
        let y = Self.page.height - top
        context.setLineWidth(0.55)
        context.setStrokeColor(Self.rule)
        context.move(to: CGPoint(x: 42, y: y))
        context.addLine(to: CGPoint(x: 553, y: y))
        context.strokePath()
    }

    struct TextBlock {
        let setter: CTFramesetter
        let width: CGFloat
        let height: CGFloat
    }

    struct Row {
        let cells: [TextBlock]
        var height: CGFloat { cells.map(\.height).max() ?? 0 }
    }
}
