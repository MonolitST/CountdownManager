import AppKit
import CountdownCore
import CoreGraphics
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The desktop rendering surface receives a validated saved-copy URL. It never owns file storage.
struct DesktopAttachmentDocument: View {
    static let controlPrefix = "desktop.attachment.document"

    let url: URL
    @State private var content: Content = .loading

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView(AppText.string("attachment.preview.loading"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .pdf(document):
                DesktopAttachmentPDFReader(document: document)
            case let .image(image):
                DesktopAttachmentImageReader(image: image)
            case let .text(text):
                DesktopAttachmentTextReader(text: text)
            case .quickLook:
                AttachmentNativePreview(url: url)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(Self.controlPrefix)
        .uiSmokeControl(id: Self.controlPrefix, value: { content.kind })
        .task(id: url) {
            content = .loading
            let source = await DesktopAttachmentDocumentLoader.shared.load(url)
            guard !Task.isCancelled else { return }
            switch source {
            case let .pdf(pageCount):
                guard let document = DesktopReadOnlyPDFDocument(url: url), !document.isLocked,
                      document.pageCount == pageCount else {
                    content = .quickLook
                    return
                }
                await document.prepareForViewing()
                guard !Task.isCancelled else { return }
                content = .pdf(document)
            case let .image(image): content = .image(image)
            case let .text(text): content = .text(text)
            case .quickLook: content = .quickLook
            }
        }
    }

    private enum Content {
        case loading, pdf(PDFDocument), image(CGImage), text(String), quickLook

        var kind: String {
            switch self {
            case .loading: return "loading"
            case .pdf: return "pdf"
            case .image: return "image"
            case .text: return "text"
            case .quickLook: return "quick-look"
            }
        }
    }
}

private final class DesktopReadOnlyPDFDocument: PDFDocument {
    private var formFieldsPrepared = false

    override var allowsFormFieldEntry: Bool { !formFieldsPrepared && super.allowsFormFieldEntry }

    @MainActor
    func prepareForViewing() async {
        // PDFKit needs the original permissions while applying widget flags. Once those flags are set,
        // the document permission also blocks value changes through native accessibility text fields.
        for index in 0..<pageCount {
            if index > 0, index.isMultiple(of: 32) {
                await Task.yield()
                guard !Task.isCancelled else { return }
            }
            // Loaded annotations can report the PDF name without its leading slash.
            for annotation in page(at: index)?.annotations ?? []
                where annotation.type == "Widget" || annotation.type == PDFAnnotationSubtype.widget.rawValue {
                annotation.isReadOnly = true
            }
        }
        formFieldsPrepared = true
    }
}

/// Serial across reader selections so rapid navigation never overlaps full-size image decoding.
private actor DesktopAttachmentDocumentLoader {
    static let shared = DesktopAttachmentDocumentLoader()

    enum Source: Sendable {
        case pdf(pageCount: Int), image(CGImage), text(String), quickLook
    }

    private let maxPDFBytes = 128 * 1_024 * 1_024
    private let maxPDFPages = 2_000
    private let maxImageBytes = 64 * 1_024 * 1_024
    private let maxTextBytes = 1_024 * 1_024
    private let maxImagePixels = 40_000_000

    func load(_ url: URL) -> Source {
        guard !Task.isCancelled,
              let type = UTType(filenameExtension: url.pathExtension),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return .quickLook }
        if type.conforms(to: .pdf) {
            // PDFView lays out the continuous document on the main thread; byte size alone cannot bound that work.
            guard size <= maxPDFBytes, let document = CGPDFDocument(url as CFURL), document.isUnlocked else {
                return .quickLook
            }
            let pages = document.numberOfPages
            return (1...maxPDFPages).contains(pages) ? .pdf(pageCount: pages) : .quickLook
        }
        if type.conforms(to: .plainText), size <= maxTextBytes, let text = loadText(url) {
            return .text(text)
        }
        if type.conforms(to: .image), size <= maxImageBytes, let image = autoreleasepool(invoking: { loadImage(url) }) {
            return .image(image)
        }
        return .quickLook
    }

    private func loadText(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let data: Data
        do {
            data = try file.read(upToCount: maxTextBytes + 1) ?? Data()
        } catch {
            return nil
        }
        guard !Task.isCancelled, data.count <= maxTextBytes else { return nil }
        let text: String?
        if data.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf32)
        } else if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        guard let text, !text.utf8.contains(0) else { return nil }
        return text
    }

    private func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= maxImagePixels / height,
              !Task.isCancelled else { return nil }
        // Decode at the original dimensions while applying orientation. Animated or multi-page
        // images go to Quick Look so inspecting them here cannot silently discard frames.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

struct DesktopAttachmentDocumentToolbar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                content
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
    }
}

struct DesktopAttachmentDocumentScaleControls: View {
    let scale: String
    let value: Int
    let decreaseLabel: String
    let increaseLabel: String
    let canDecrease: Bool
    let canIncrease: Bool
    let decrease: () -> Void
    let increase: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            scaleButton("minus", label: decreaseLabel, id: "zoom-out", enabled: canDecrease, action: decrease)
            Text(scale)
                .font(.system(size: 12).monospacedDigit())
                .fixedSize()
                .accessibilityIdentifier(DesktopAttachmentDocument.controlPrefix + ".scale")
                .uiSmokeControl(id: DesktopAttachmentDocument.controlPrefix + ".scale", value: { String(value) })
            scaleButton("plus", label: increaseLabel, id: "zoom-in", enabled: canIncrease, action: increase)
        }
    }

    private func scaleButton(_ symbol: String, label: String, id: String, enabled: Bool,
                             action: @escaping () -> Void) -> some View {
        let controlID = DesktopAttachmentDocument.controlPrefix + "." + id
        return Button(action: action) {
            Image(systemName: symbol)
                .frame(minWidth: 18)
                .accessibilityHidden(true)
        }
        .buttonStyle(.bordered)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(controlID)
        .uiSmokeControl(id: controlID, action: action)
        .disabled(!enabled)
    }
}

private struct DesktopAttachmentImageReader: View {
    let image: CGImage
    @Environment(\.locale) private var locale
    @State private var fixedScale: CGFloat?

    private var intrinsicSize: CGSize { CGSize(width: image.width, height: image.height) }

    var body: some View {
        GeometryReader { geometry in
            let viewport = NSScrollView.contentSize(forFrameSize: geometry.size, horizontalScrollerClass: nil,
                                                    verticalScrollerClass: NSScroller.self, borderType: .noBorder,
                                                    controlSize: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
            let fitted = min(1, max(1, viewport.width - DesktopAttachmentImageScrollView.margin * 2) / intrinsicSize.width)
            let minimumScale = min(0.10, fitted)
            let scale = fixedScale ?? fitted
            let percentage = Int((scale * 100).rounded())
            VStack(spacing: 0) {
                DesktopAttachmentDocumentToolbar {
                    DesktopAttachmentDocumentScaleControls(
                        scale: Double(scale).formatted(.percent.precision(.fractionLength(0)).locale(locale)),
                        value: percentage,
                        decreaseLabel: AppText.string("attachment.reader.zoomOut"),
                        increaseLabel: AppText.string("attachment.reader.zoomIn"),
                        canDecrease: scale > minimumScale,
                        canIncrease: scale < 4,
                        decrease: { fixedScale = max(minimumScale, scale / 1.25) },
                        increase: { fixedScale = min(4, scale * 1.25) }
                    )
                    imageModeButton(AppText.string("attachment.reader.fitWidth"), id: "fit-width",
                                    selected: fixedScale == nil) { fixedScale = nil }
                    imageModeButton(
                        Double(1).formatted(.percent.locale(locale)),
                        id: "actual-size", selected: fixedScale == 1,
                        label: AppText.string("attachment.reader.actualSize")
                    ) { fixedScale = 1 }
                }
                DesktopAttachmentImageHost(image: image, size: intrinsicSize, scale: scale,
                                           label: AppText.string("attachment.reader.image"))
            }
        }
    }

    private func imageModeButton(_ title: String, id: String, selected: Bool, label: String? = nil,
                                 action: @escaping () -> Void) -> some View {
        let controlID = DesktopAttachmentDocument.controlPrefix + "." + id
        return Button(action: action) {
            Text(title).fontWeight(selected ? .semibold : .regular)
        }
        .buttonStyle(.bordered)
        .help(label ?? title)
        .accessibilityLabel(label ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(controlID)
        .uiSmokeControl(id: controlID, action: action, value: { selected ? "selected" : "unselected" })
    }
}

private struct DesktopAttachmentImageHost: NSViewRepresentable {
    let image: CGImage
    let size: CGSize
    let scale: CGFloat
    let label: String

    func makeNSView(context: Context) -> DesktopAttachmentImageScrollView {
        DesktopAttachmentImageScrollView(image: NSImage(cgImage: image, size: size))
    }

    func updateNSView(_ scrollView: DesktopAttachmentImageScrollView, context: Context) {
        scrollView.imageSize = CGSize(width: size.width * scale, height: size.height * scale)
        scrollView.imageLabel = label
    }
}

private final class DesktopAttachmentImageScrollView: NSScrollView {
    static let margin: CGFloat = 12
    private let imageCanvas = NSView()
    private let imageView = NSImageView()

    var imageSize: CGSize = .zero {
        didSet { if oldValue != imageSize { needsLayout = true } }
    }

    var imageLabel: String {
        get { imageView.accessibilityLabel() ?? "" }
        set { imageView.setAccessibilityLabel(newValue) }
    }

    init(image: NSImage) {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        documentView = imageCanvas
        imageCanvas.addSubview(imageView)
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let viewport = contentView.bounds
        let priorImage = imageView.frame
        let canvasSize = CGSize(width: max(viewport.width, imageSize.width + Self.margin * 2),
                                height: max(viewport.height, imageSize.height + Self.margin * 2))
        let nextImage = CGRect(x: (canvasSize.width - imageSize.width) / 2,
                               y: (canvasSize.height - imageSize.height) / 2,
                               width: imageSize.width, height: imageSize.height)
        guard canvasSize != imageCanvas.frame.size || priorImage != nextImage else { return }
        imageCanvas.setFrameSize(canvasSize)
        imageView.frame = nextImage
        let origin: CGPoint
        if priorImage.width > 0, priorImage.height > 0 {
            let visibleX = (viewport.midX - priorImage.minX) / priorImage.width
            let visibleY = (viewport.midY - priorImage.minY) / priorImage.height
            origin = CGPoint(x: nextImage.minX + visibleX * nextImage.width - viewport.width / 2,
                             y: nextImage.minY + visibleY * nextImage.height - viewport.height / 2)
        } else {
            // A new document starts at its top-left when larger than the viewport.
            origin = CGPoint(x: 0, y: max(0, canvasSize.height - viewport.height))
        }
        contentView.scroll(to: contentView.constrainBoundsRect(CGRect(origin: origin, size: viewport.size)).origin)
        reflectScrolledClipView(contentView)
    }
}
