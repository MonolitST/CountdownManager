import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Media generated only by explicit isolated regression/smoke fixtures.
package enum UISmokeAttachmentMedia {
    package static func make(in directory: URL, realisticPreview: Bool = false, minimumCount: Int = 15) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let imageName = realisticPreview ? "Письмо с правками.png" : "Фото к встрече.png"
        let pdfName = realisticPreview ? "Условия печати.pdf" : "Документ с двумя страницами.pdf"
        let names = [imageName, pdfName, "Короткое видео.mp4", "Повреждённый пример.png", "Переписка.txt"]
            + (6...max(6, minimumCount)).map { "Материал \($0) — длинное имя с подробностями встречи и дополнительными пояснениями.txt" }
        let urls = names.map { directory.appendingPathComponent($0) }
        guard urls.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) else {
            throw CocoaError(.fileWriteFileExists)
        }
        if realisticPreview {
            try writeReaderImage(to: urls[0])
            try writeReaderPDF(to: urls[1])
        } else {
            try writePNG(to: urls[0])
            try writePDF(to: urls[1])
        }
        guard let video = Data(base64Encoded: movieBase64, options: .ignoreUnknownCharacters) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try video.write(to: urls[2])
        try Data("Intentionally invalid PNG fixture".utf8).write(to: urls[3])
        for (index, url) in urls.enumerated() where index >= 4 {
            let text = realisticPreview && index == 4 ? correspondence : "Isolated synthetic correspondence \(index + 1)"
            try Data(text.utf8).write(to: url)
        }
        return urls
    }

    static func makeReaderBoundaryMedia(in directory: URL) throws -> [URL] {
        let widePDF = directory.appendingPathComponent("Панорамная страница.pdf")
        let manyPagesPDF = directory.appendingPathComponent("Двадцать тысяч страниц.pdf")
        let wideImage = directory.appendingPathComponent("Панорамный снимок.png")
        let scrollingPDF = directory.appendingPathComponent("Портрет и короткая панорама.pdf")
        let equalWidthPDF = directory.appendingPathComponent("Три портретные страницы.pdf")
        try writeReaderBoundaryPDF(to: widePDF, width: 10_040, count: 1)
        try writeReaderBoundaryPDF(to: manyPagesPDF, width: 612, count: 20_000)
        try writeReaderImage(to: wideImage, width: 10_000, height: 1_000)
        try writeScrollingPDF(to: scrollingPDF)
        try writeReaderBoundaryPDF(to: equalWidthPDF, width: 612, height: 1_200, count: 3)
        return [widePDF, manyPagesPDF, wideImage, scrollingPDF, equalWidthPDF]
    }

    @MainActor
    static func makeReaderPDFForm(in directory: URL) throws -> URL {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for heading in ["Instructions for the form", "Confirmation field"] {
            context.beginPDFPage(nil)
            drawLine(heading, at: CGPoint(x: 54, y: 728), size: 24, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        guard let document = PDFDocument(data: data as Data), let page = document.page(at: 1) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let checkbox = PDFAnnotation(bounds: CGRect(x: 54, y: 680, width: 25, height: 25),
                                     forType: .widget, withProperties: nil)
        checkbox.widgetFieldType = .button
        checkbox.widgetControlType = .checkBoxControl
        checkbox.fieldName = "confirmation"
        checkbox.buttonWidgetState = .offState
        page.addAnnotation(checkbox)
        let text = PDFAnnotation(bounds: CGRect(x: 54, y: 630, width: 220, height: 25),
                                 forType: .widget, withProperties: nil)
        text.widgetFieldType = .text
        text.fieldName = "details"
        text.widgetStringValue = "Already filled"
        page.addAnnotation(text)
        let url = directory.appendingPathComponent("Проверка формы PDF.pdf")
        guard document.write(to: url) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    private static let correspondence = """
        От: Марина, типография «Формат»
        Кому: Редакция
        Тема: Заказ 0412, контрольный экземпляр

        Добрый день! Получили буклет на 48 страниц. Первый контрольный экземпляр подготовим в понедельник. Бумагу для обложки и блока уже отложили.

        Перед запуском нужно сверить две вещи. Во-первых, адрес на последней странице. В присланном PDF остался старый номер подъезда. Во-вторых, проверьте подпись под фотографией на странице 23. В буклете она должна занимать две строки.

        Если будете менять страницу, пришлите заново весь PDF. В теме сообщения оставьте номер заказа, чтобы файл попал к правильной версии.

        — Предыдущее письмо —

        Привет, Марина! Прикладываю итоговый макет. Проверьте, пожалуйста, мелкий текст на обороте, особенно подписи и условия участия. Когда контрольный экземпляр будет готов, я подъеду и сверю его с согласованным файлом.

        Спасибо!
        Анна
        """

    private static let proofParagraphs = [
        "Заказ 0412 · Буклет «Зимняя программа» · 48 страниц",
        "Перед передачей в печать проверьте формат страниц и вылеты.",
        "Значимые элементы оставьте минимум в 5 мм от линии реза.",
        "Мелкие подписи проверьте при масштабе 100%. Для тонких линий",
        "используйте один цвет. Особенно внимательно посмотрите выходные",
        "данные на последней странице и подписи под фотографиями.",
        "Обложка: матовая мелованная бумага, 250 г/м².",
        "Внутренний блок: немелованная бумага, 120 г/м².",
        "Переплёт: скоба. Волокна бумаги направлены вдоль корешка.",
        "Перед запуском подтвердите контрольную печать письменно.",
        "Если меняется хотя бы одна страница, отправьте новую редакцию",
        "целиком и сохраните нумерацию. Укажите номер заказа в письме."
    ]

    private static func writeReaderPDF(to url: URL) throws {
        var page = CGRect(x: 0, y: 0, width: 612, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &page, nil) else { throw CocoaError(.fileWriteUnknown) }
        for (index, title) in ["Условия печати", "Контрольный оттиск"].enumerated() {
            if index == 1 { page = CGRect(x: 0, y: 0, width: 960, height: 612) }
            let pageBox = Data(bytes: &page, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: pageBox] as CFDictionary)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(page)
            drawLine("Типография «Формат» · Заказ 0412", at: CGPoint(x: 54, y: page.height - 58), size: 10, in: context)
            context.setFillColor(CGColor(gray: 0.75, alpha: 1))
            context.fill(CGRect(x: 54, y: page.height - 72, width: page.width - 108, height: 1))
            drawLine(title, at: CGPoint(x: 54, y: page.height - 111), size: 28, in: context)
            let lines = index == 0 ? proofParagraphs : Array(proofParagraphs.reversed())
            for (position, line) in lines.enumerated() {
                drawLine(line, at: CGPoint(x: 54, y: page.height - 142 - 23 * CGFloat(position)), size: 11, in: context)
            }
            drawLine("Типография «Формат» · \(index + 1) / 2", at: CGPoint(x: 54, y: 47), size: 10, in: context)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func writeReaderBoundaryPDF(to url: URL, width: CGFloat, height: CGFloat = 792, count: Int) throws {
        var page = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext(url as CFURL, mediaBox: &page, nil) else { throw CocoaError(.fileWriteUnknown) }
        for _ in 0..<count {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func writeScrollingPDF(to url: URL) throws {
        let portrait = CGRect(x: 0, y: 0, width: 612, height: 1_200)
        let panorama = CGRect(x: 0, y: 0, width: 5_000, height: 500)
        var mediaBox = portrait
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { throw CocoaError(.fileWriteUnknown) }
        for (index, bounds) in [portrait, panorama, portrait].enumerated() {
            mediaBox = bounds
            let pageBox = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: pageBox] as CFDictionary)
            drawLine("Страница \(index + 1)", at: CGPoint(x: 54, y: bounds.height - 56), size: 24, in: context)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func writeReaderImage(to url: URL, width: Int = 1280, height: Int = 840) throws {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.21, green: 0.34, blue: 0.49, alpha: 1))
        context.fill(CGRect(x: 0, y: 775, width: width, height: 65))
        drawLine("Почта · Редакция", at: CGPoint(x: 35, y: 799), size: 18, color: CGColor(gray: 1, alpha: 1), in: context)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 182, y: 0, width: width - 182, height: 775))
        drawLine("Входящие", at: CGPoint(x: 35, y: 720), size: 15, in: context)
        drawLine("Отправленные", at: CGPoint(x: 35, y: 684), size: 15, in: context)
        drawLine("Правки к контрольной печати", at: CGPoint(x: 231, y: 717), size: 26, in: context)
        drawLine("Марина · Типография «Формат»", at: CGPoint(x: 231, y: 677), size: 14, in: context)
        for (index, line) in proofParagraphs.enumerated() {
            drawLine(line, at: CGPoint(x: 231, y: 620 - CGFloat(index) * 26), size: 13, in: context)
        }
        try writeImage(context, to: url)
    }

    private static func drawLine(_ text: String, at point: CGPoint, size: CGFloat,
                                 color: CGColor = CGColor(gray: 0.13, alpha: 1), in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): color
        ]
        context.textPosition = point
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), context)
    }

    private static func writePNG(to url: URL) throws {
        guard let context = CGContext(data: nil, width: 128, height: 80, bitsPerComponent: 8, bytesPerRow: 512,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.65, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 80))
        context.setFillColor(CGColor(red: 0.95, green: 0.75, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 10, y: 12, width: 35, height: 56))
        try writeImage(context, to: url)
    }

    private static func writeImage(_ context: CGContext, to url: URL) throws {
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func writePDF(to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 160, height: 100)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        // Distinct page colors let acceptance prove page zero, not merely any PDF representation.
        for color in [CGColor(red: 0.95, green: 0.05, blue: 0.05, alpha: 1),
                      CGColor(red: 0.05, green: 0.95, blue: 0.05, alpha: 1)] {
            context.beginPDFPage(nil)
            context.setFillColor(color)
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
    }

    // 0.6-second 96×64 H.264 MP4, three identical blue/gold synthetic frames; no runtime encoder.
    private static let movieBase64 = """
        AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAMtbW9vdgAAAGxtdmhkAAAAAAAAAAAAAAAAAAAD6AAAAlgAAQAAAQAA
        AAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAA
        Alh0cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAAlgAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAA
        AAAAAAAAAAAAAABAAAAAAGAAAABAAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAJYAAAAAAABAAAAAAHQbWRpYQAAACBtZGhk
        AAAAAAAAAAAAAAAAAAAoAAAAGABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABe21p
        bmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAATtzdGJsAAAAt3N0c2QA
        AAAAAAAAAQAAAKdhdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAGAAQABIAAAASAAAAAAAAAABFExhdmM2My4xLjEwMSBsaWJ4
        MjY0AAAAAAAAAAAAAAAAGP//AAAALWF2Y0MBQsAK/+EAFmdCwAraGJsBEAAAAwAQAAADAKDxImoBAARozg/IAAAAEHBhc3AAAAAB
        AAAAAQAAABRidHJ0AAAAAAAAJ0UAAAAAAAAAGHN0dHMAAAAAAAAAAQAAAAMAAAgAAAAAFHN0c3MAAAAAAAAAAQAAAAEAAAAcc3Rz
        YwAAAAAAAAABAAAAAQAAAAMAAAABAAAAIHN0c3oAAAAAAAAAAAAAAAMAAALDAAAAJQAAAAoAAAAUc3RjbwAAAAAAAAABAAADXQAA
        AGF1ZHRhAAAAWW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALGlsc3QAAAAkqXRvbwAAABxkYXRh
        AAAAAQAAAABMYXZmNjMuMS4xMDEAAAAIZnJlZQAAAvptZGF0AAACUwYF//9P3EXpvebZSLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2
        NSByMzIyMiBiMzU2MDVhIC0gSC4yNjQvTVBFRy00IEFWQyBjb2RlYyAtIENvcHlsZWZ0IDIwMDMtMjAyNSAtIGh0dHA6Ly93d3cu
        dmlkZW9sYW4ub3JnL3gyNjQuaHRtbCAtIG9wdGlvbnM6IGNhYmFjPTAgcmVmPTEgZGVibG9jaz0wOjA6MCBhbmFseXNlPTA6MCBt
        ZT1kaWEgc3VibWU9MCBwc3k9MSBwc3lfcmQ9MS4wMDowLjAwIG1peGVkX3JlZj0wIG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRy
        ZWxsaXM9MCA4eDhkY3Q9MCBjcW09MCBkZWFkem9uZT0yMSwxMSBmYXN0X3Bza2lwPTEgY2hyb21hX3FwX29mZnNldD0wIHRocmVh
        ZHM9MiBsb29rYWhlYWRfdGhyZWFkcz0xIHNsaWNlZF90aHJlYWRzPTAgbnI9MCBkZWNpbWF0ZT0xIGludGVybGFjZWQ9MCBibHVy
        YXlfY29tcGF0PTAgY29uc3RyYWluZWRfaW50cmE9MCBiZnJhbWVzPTAgd2VpZ2h0cD0wIGtleWludD0yNTAga2V5aW50X21pbj01
        IHNjZW5lY3V0PTAgaW50cmFfcmVmcmVzaD0wIHJjPWNyZiBtYnRyZWU9MCBjcmY9MjMuMCBxY29tcD0wLjYwIHFwbWluPTAgcXBt
        YXg9NjkgcXBzdGVwPTQgaXBfcmF0aW89MS40MCBhcT0wAIAAAABoZYiEOhGA4AAguAACCCAAIApPggABADAMFLBAAFgc8a82HwcA
        AQ3AABDBwQAAQJwABAMQgAAgHAA6JycnWbrp666666euuubAcAAQXQABBAAAEAQB3ggABACAOElAgAC4Mce1LieuuvAAAAAhQZog
        E68EkUMUMUMUMPBX1GFJT8x+bgkigxQYoMUGNBpoAAAABkGaQBOgzA==
        """
}
