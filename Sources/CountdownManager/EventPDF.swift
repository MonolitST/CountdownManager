import AppKit
import CoreText
import CountdownCore

enum EventPDFSource: String {
    case panel = "main.panel"
    case desktop = "desktop.window"
}

enum EventPDFExportPhase {
    case idle, choosingDestination, writing, failed

    var isActive: Bool { self == .choosingDestination || self == .writing }
}

package struct EventPDF: Sendable {
    static let symbol = "arrow.down.doc"
    private let title: String
    private let date: String
    private let note: String?
    private let subtasks: [(text: String, isCompleted: Bool)]
    private let checklistHeading: String
    package let filename: String

    package init(event: Countdown) {
        title = event.displayTitle
        date = humanDateLabel(event.date)
        note = event.note
        subtasks = checklistDisplayOrder(event.subtasks).map { ($0.text, $0.isCompleted) }
        checklistHeading = AppText.string("subtask.heading")
        filename = Self.filename(day: event.date, title: title)
    }

    package func render() throws -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 420, height: 640)
        let metadata = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Countdown Manager"]
        guard let consumer = CGDataConsumer(data: data),
              let graphics = CGContext(consumer: consumer, mediaBox: &page, metadata as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let text = documentText()
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: page.insetBy(dx: 30, dy: 32), transform: nil)
        var offset = 0
        while offset < text.length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else {
                graphics.closePDF()
                throw CocoaError(.fileWriteUnknown)
            }
            graphics.beginPDFPage(nil)
            CTFrameDraw(frame, graphics)
            graphics.endPDFPage()
            offset = visible.location + visible.length
        }
        graphics.closePDF()
        return data as Data
    }

    private func documentText() -> NSAttributedString {
        let text = NSMutableAttributedString()
        let body = CTFontCreateWithName("HelveticaNeue" as CFString, 17, nil)
        let heading = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 15, nil)
        let titleFont = CTFontCreateWithName("Georgia" as CFString, 28, nil)
        Self.append(title, to: text, font: titleFont, spacing: 8)
        Self.append(date, to: text, font: heading, spacing: 21, color: CGColor(red: 0.52, green: 0.24, blue: 0.17, alpha: 1))
        if let note, !note.isEmpty {
            let lines = note.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for (index, line) in lines.enumerated() {
                Self.append(String(line), to: text, font: body, spacing: index == lines.count - 1 ? 20 : 0)
            }
        }
        if !subtasks.isEmpty {
            Self.append(checklistHeading, to: text, font: heading, spacing: 9)
            for subtask in subtasks {
                let checkbox = subtask.isCompleted ? "☑︎" : "☐"
                let lines = subtask.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                for (index, line) in lines.enumerated() {
                    let value = index == 0 ? "\(checkbox)\t\(line)" : String(line)
                    Self.append(value, to: text, font: body, spacing: index == lines.count - 1 ? 10 : 0,
                                indent: 24, firstLineIndent: index == 0 ? 0 : 24)
                }
            }
        }
        return text
    }

    private static func append(
        _ value: String, to text: NSMutableAttributedString, font: CTFont, spacing: CGFloat,
        color: CGColor = CGColor(gray: 0.13, alpha: 1), indent: CGFloat = 0, firstLineIndent: CGFloat = 0
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = spacing
        paragraph.headIndent = indent
        paragraph.firstLineHeadIndent = firstLineIndent
        if indent > 0 {
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            paragraph.defaultTabInterval = indent
        }
        text.append(NSAttributedString(string: value + "\n", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            .paragraphStyle: paragraph
        ]))
    }

    private static func filename(day: Day, title: String) -> String {
        let date = String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
        let cleanTitle = title.components(separatedBy: invalid).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var shortened = ""
        for character in cleanTitle {
            guard shortened.utf8.count + character.utf8.count <= 160 else { break }
            shortened.append(character)
        }
        shortened = shortened.trimmingCharacters(in: .whitespaces)
        return shortened.isEmpty ? "\(date).pdf" : "\(date) — \(shortened).pdf"
    }
}

package actor EventPDFFileWriter {
    package init() {}

    package func write(_ pdf: EventPDF, to destination: URL) throws {
        try pdf.render().write(to: destination, options: .atomic)
    }
}
