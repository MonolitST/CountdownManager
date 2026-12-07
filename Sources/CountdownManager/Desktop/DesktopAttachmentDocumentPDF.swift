import AppKit
import CountdownCore
import PDFKit
import SwiftUI

struct DesktopAttachmentPDFReader: View {
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    let document: PDFDocument
    @Environment(\.locale) private var locale
    @StateObject private var controls = DesktopAttachmentPDFControls()

    private var prefix: String { DesktopAttachmentDocument.controlPrefix }

    var body: some View {
        VStack(spacing: 0) {
            DesktopAttachmentDocumentToolbar {
                DesktopAttachmentDocumentScaleControls(
                    scale: Double(controls.status.scale).formatted(.percent.precision(.fractionLength(0)).locale(locale)),
                    value: Int((controls.status.scale * 100).rounded()),
                    decreaseLabel: AppText.string("attachment.reader.zoomOut"),
                    increaseLabel: AppText.string("attachment.reader.zoomIn"),
                    canDecrease: controls.status.canZoomOut,
                    canIncrease: controls.status.canZoomIn,
                    decrease: { controls.zoom(by: 1 / 1.25) },
                    increase: { controls.zoom(by: 1.25) }
                )
                Button(action: controls.fitWidth) {
                    Text(AppText.string("attachment.reader.fitWidth"))
                        .fontWeight(controls.status.fitsWidth ? .semibold : .regular)
                }
                .buttonStyle(.bordered)
                .accessibilityAddTraits(controls.status.fitsWidth ? .isSelected : [])
                .accessibilityIdentifier(prefix + ".fit-width")
                .uiSmokeControl(id: prefix + ".fit-width", action: controls.fitWidth,
                                value: { controls.status.fitsWidth ? "selected" : "unselected" })
                Text(AppText.string("attachment.reader.page",
                                    controls.status.page.formatted(.number.locale(locale)),
                                    document.pageCount.formatted(.number.locale(locale))))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(palette.nativeSecondary(for: colorScheme))
                    .accessibilityIdentifier(prefix + ".page")
                    .uiSmokeControl(id: prefix + ".page", value: { "\(controls.status.page)/\(document.pageCount)" })
            }
            DesktopAttachmentPDFHost(document: document, controls: controls)
        }
    }
}

@MainActor
private final class DesktopAttachmentPDFControls: ObservableObject {
    struct Status: Equatable {
        var scale: CGFloat = 1
        var page = 1
        var fitsWidth = true
        var canZoomIn = false
        var canZoomOut = false
    }

    @Published private(set) var status = Status()
    weak var view: DesktopAttachmentPDFView?

    func zoom(by factor: CGFloat) {
        view?.zoom(by: factor)
        refresh()
    }

    func fitWidth() {
        view?.fitWidth()
        refresh()
    }

    func refresh() {
        guard let view, let document = view.document else { return }
        let scale = view.scaleFactor
        guard scale.isFinite, scale > 0 else { return }
        let index = view.readingPage.map(document.index(for:)) ?? 0
        let page = (0..<document.pageCount).contains(index) ? index + 1 : 1
        let next = Status(scale: scale, page: page,
                          fitsWidth: view.fitsWidth, canZoomIn: view.canZoomIn, canZoomOut: view.canZoomOut)
        if status != next { status = next }
    }
}

private struct DesktopAttachmentPDFHost: NSViewRepresentable {
    let document: PDFDocument
    let controls: DesktopAttachmentPDFControls
    @Environment(\.countdownPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var backgroundColor: NSColor {
        palette.native("attachment_pdf.background", for: colorScheme, highContrast: palette.highContrast,
                       fallback: .underPageBackgroundColor)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> DesktopAttachmentPDFView {
        let view = DesktopAttachmentPDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = backgroundColor
        view.pageBreakMargins = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        view.minScaleFactor = 0.10
        view.maxScaleFactor = 4
        view.document = document
        view.autoScales = false
        controls.view = view
        context.coordinator.observe(view, controls: controls)
        return view
    }

    func updateNSView(_ view: DesktopAttachmentPDFView, context: Context) {
        if view.backgroundColor != backgroundColor { view.backgroundColor = backgroundColor }
        context.coordinator.observeScroll(of: view)
    }

    static func dismantleNSView(_ view: DesktopAttachmentPDFView, coordinator: Coordinator) {
        coordinator.stop()
        view.restoreScrollInsets()
        view.document = nil
    }

    @MainActor
    final class Coordinator {
        private var observations: [NSObjectProtocol] = []
        private var clipObservations: [NSObjectProtocol] = []
        private weak var observedClip: NSClipView?
        private weak var controls: DesktopAttachmentPDFControls?

        func observe(_ view: DesktopAttachmentPDFView, controls: DesktopAttachmentPDFControls) {
            self.controls = controls
            let center = NotificationCenter.default
            let names: [Notification.Name] = [.PDFViewPageChanged, .PDFViewScaleChanged]
            for name in names {
                let token = center.addObserver(forName: name, object: view, queue: .main) { [weak self, weak view] _ in
                    // The first notification can arrive inside AppKit layout during a SwiftUI update.
                    DispatchQueue.main.async {
                        guard let self, let view, self.controls?.view === view else { return }
                        if name == .PDFViewScaleChanged { view.recognizeNativeZoom() }
                        self.controls?.refresh()
                    }
                }
                observations.append(token)
            }
            let styleObservation = center.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
            ) { [weak self, weak view] _ in
                DispatchQueue.main.async {
                    guard let self, let view, self.controls?.view === view else { return }
                    view.refitAfterViewportGeometryChange()
                    self.controls?.refresh()
                }
            }
            observations.append(styleObservation)
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.controls?.view === view else { return }
                self.observeScroll(of: view)
                self.controls?.refresh()
            }
        }

        func observeScroll(of view: DesktopAttachmentPDFView) {
            guard let clip = view.readingClipView, observedClip !== clip else { return }
            removeClipObservations()
            observedClip = clip
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                let token = NotificationCenter.default.addObserver(forName: name, object: clip, queue: .main) {
                    [weak self, weak view, weak clip] _ in
                    DispatchQueue.main.async {
                        guard let self, let view, let clip, self.controls?.view === view,
                              self.observedClip === clip else { return }
                        // Native scrolling moves the bounds origin and only refreshes the page label.
                        if name == NSView.frameDidChangeNotification { view.refitAfterViewportGeometryChange() }
                        self.controls?.refresh()
                    }
                }
                clipObservations.append(token)
            }
        }

        private func removeClipObservations() {
            for observation in clipObservations { NotificationCenter.default.removeObserver(observation) }
            clipObservations.removeAll()
        }

        func stop() {
            for observation in observations { NotificationCenter.default.removeObserver(observation) }
            observations.removeAll()
            removeClipObservations()
            observedClip = nil
            controls?.view = nil
            controls = nil
        }
    }
}

private final class DesktopAttachmentPDFView: PDFView {
    private struct PagePosition {
        let page: PDFPage
        let point: NSPoint
        let alignsTop: Bool
    }

    private struct AppliedFit {
        let scale: CGFloat
        let viewportWidth: CGFloat
    }

    private struct ScrollInsets {
        let content: NSEdgeInsets
        let adjustsAutomatically: Bool
    }

    private(set) var fitsWidth = true
    private var appliedFit: AppliedFit?
    private var widestPageWidth: CGFloat?
    private var resizePosition: PagePosition?
    private var applyingFit = false
    private var originalScrollInsets: ScrollInsets?

    var readingPage: PDFPage? {
        guard let clip = readingClipView, !clip.bounds.isEmpty, let documentCenterX else { return currentPage }
        let viewport = convert(clip.bounds, from: clip)
        return page(for: NSPoint(x: documentCenterX, y: viewport.midY), nearest: true) ?? currentPage
    }
    var readingClipView: NSClipView? { readingScrollView?.contentView }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = !applyingFit && newSize != frame.size
        if changed, !fitsWidth || appliedFit != nil, resizePosition == nil {
            resizePosition = readingPosition
        }
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard !applyingFit, let scroll = readingScrollView else { return }
        let position = resizePosition
        resizePosition = nil
        let width = fitsWidth ? reservedViewportWidth(in: scroll) : nil
        if let width, appliedFit?.viewportWidth != width {
            applyFit(in: scroll, width: width, position: position)
        } else if let position {
            updateScrollInsets(in: scroll)
            align(page: position.page, position: position, in: scroll, centerHorizontally: fitsWidth)
        }
    }

    func fitWidth() {
        guard let scroll = readingScrollView else { return }
        let position = readingPosition
        fitsWidth = true
        applyFit(in: scroll, width: reservedViewportWidth(in: scroll), position: position)
    }

    func refitAfterViewportGeometryChange() {
        guard fitsWidth, !applyingFit, let scroll = readingScrollView else { return }
        let width = reservedViewportWidth(in: scroll)
        guard appliedFit?.viewportWidth != width else { return }
        let position = resizePosition ?? (appliedFit == nil ? nil : readingPosition)
        resizePosition = nil
        applyFit(in: scroll, width: width, position: position)
    }

    func zoom(by factor: CGFloat) {
        let position = readingPosition
        beginManualZoom()
        scaleFactor = min(maxScaleFactor, max(minScaleFactor, scaleFactor * factor))
        guard let scroll = readingScrollView else { return }
        updateScrollInsets(in: scroll)
        if let position {
            align(page: position.page, position: position, in: scroll, centerHorizontally: false)
        }
    }

    private func beginManualZoom() {
        fitsWidth = false
        resizePosition = nil
    }

    func recognizeNativeZoom() {
        if fitsWidth, let appliedFit, abs(scaleFactor - appliedFit.scale) > 0.000_001 {
            beginManualZoom()
        }
        guard !fitsWidth, let scroll = readingScrollView else { return }
        let position = readingPosition
        if updateScrollInsets(in: scroll), let position {
            align(page: position.page, position: position, in: scroll, centerHorizontally: false)
        }
    }

    @discardableResult
    func restoreScrollInsets() -> Bool {
        guard let originalScrollInsets else { return false }
        self.originalScrollInsets = nil
        guard let scroll = readingScrollView else { return false }
        scroll.contentInsets = originalScrollInsets.content
        scroll.automaticallyAdjustsContentInsets = originalScrollInsets.adjustsAutomatically
        return true
    }

    private var readingScrollView: NSScrollView? { documentView?.enclosingScrollView }

    private var documentCenterX: CGFloat? {
        guard let documentView else { return nil }
        return convert(NSPoint(x: documentView.bounds.midX, y: documentView.bounds.midY), from: documentView).x
    }

    private var readingPosition: PagePosition? {
        guard let page = readingPage, let clip = readingClipView, !clip.bounds.isEmpty else { return nil }
        return position(on: page, in: clip)
    }

    private func position(on page: PDFPage, in clip: NSClipView) -> PagePosition {
        let pageRect = convert(page.bounds(for: displayBox), from: page)
        let viewport = convert(clip.bounds, from: clip)
        let pageTop = isFlipped ? pageRect.minY : pageRect.maxY
        let viewportTop = isFlipped ? viewport.minY : viewport.maxY
        let alignsTop = abs(pageTop - viewportTop) <= max(1, pageBreakMargins.top * scaleFactor)
        let y = alignsTop ? pageTop : min(pageRect.maxY, max(pageRect.minY, viewport.midY))
        return PagePosition(page: page, point: convert(NSPoint(x: viewport.midX, y: y), to: page), alignsTop: alignsTop)
    }

    private func reservedViewportWidth(in scroll: NSScrollView) -> CGFloat {
        // A legacy scrollbar can hide or appear during scrolling. Reserve its width in either state.
        NSScrollView.contentSize(forFrameSize: scroll.bounds.size, horizontalScrollerClass: nil,
                                 verticalScrollerClass: NSScroller.self, borderType: scroll.borderType,
                                 controlSize: .regular, scrollerStyle: scroll.scrollerStyle).width
    }

    private func applyFit(in scroll: NSScrollView, width: CGFloat, position: PagePosition?) {
        guard !applyingFit, let page = position?.page ?? document?.page(at: 0),
              let pageWidth = measureWidestPageWidth() else { return }
        let margins = pageBreakMargins
        let rowWidth = pageWidth + margins.left + margins.right
        guard rowWidth.isFinite, pageWidth > 0, width > 0 else { return }
        let scale = min(maxScaleFactor, width / rowWidth)
        guard scale.isFinite, scale > 0 else { return }
        applyingFit = true
        defer { applyingFit = false }
        minScaleFactor = min(0.10, scale)
        if abs(scaleFactor - scale) * pageWidth > 0.25 { scaleFactor = scale }
        appliedFit = AppliedFit(scale: scaleFactor, viewportWidth: width)
        updateScrollInsets(in: scroll)
        align(page: page, position: position, in: scroll, centerHorizontally: true)
    }

    private func measureWidestPageWidth() -> CGFloat? {
        if let widestPageWidth { return widestPageWidth }
        guard let document, scaleFactor.isFinite, scaleFactor > 0 else { return nil }
        var widest: CGFloat = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            // PDFKit conversion measures the displayed width of rotated crop boxes as well.
            let width = convert(page.bounds(for: displayBox), from: page).width / scaleFactor
            if width.isFinite { widest = max(widest, width) }
        }
        guard widest > 0 else { return nil }
        widestPageWidth = widest
        return widest
    }

    @discardableResult
    private func updateScrollInsets(in scroll: NSScrollView) -> Bool {
        guard let document, document.pageCount > 1,
              let first = document.page(at: 0), let last = document.page(at: document.pageCount - 1) else {
            return restoreScrollInsets()
        }
        let viewportHeight = convert(scroll.contentView.bounds, from: scroll.contentView).height
        let firstHeight = convert(first.bounds(for: displayBox), from: first).height
        let lastHeight = convert(last.bounds(for: displayBox), from: last).height
        // Continuous PDFKit selects the page at the viewport center. Short edge pages need enough
        // leading or trailing scroll range to reach that center at the current scale.
        let top = max(0, (viewportHeight - firstHeight) / 2)
        let bottom = max(0, (viewportHeight - lastHeight) / 2)
        guard top > 0.5 || bottom > 0.5 else {
            return restoreScrollInsets()
        }
        let original = originalScrollInsets
            ?? ScrollInsets(content: scroll.contentInsets, adjustsAutomatically: scroll.automaticallyAdjustsContentInsets)
        originalScrollInsets = original
        scroll.automaticallyAdjustsContentInsets = false
        let insets = NSEdgeInsets(top: original.content.top + top, left: original.content.left,
                                  bottom: original.content.bottom + bottom, right: original.content.right)
        guard scroll.contentInsets.top != insets.top || scroll.contentInsets.bottom != insets.bottom else { return false }
        scroll.contentInsets = insets
        return true
    }

    private func align(page: PDFPage, position: PagePosition?, in scroll: NSScrollView, centerHorizontally: Bool) {
        let clip = scroll.contentView
        let rect = convert(page.bounds(for: displayBox), from: page)
        let viewport = convert(clip.bounds, from: clip)
        let topAlignedCenter = isFlipped ? rect.minY + viewport.height / 2 : rect.maxY - viewport.height / 2
        let readingPoint = position.map { convert($0.point, from: page) }
        let x = centerHorizontally ? (documentCenterX ?? rect.midX) : (readingPoint?.x ?? rect.midX)
        let targetY = position?.alignsTop == false ? (readingPoint?.y ?? topAlignedCenter) : topAlignedCenter
        // While restoring a bookmark, a very short page must still contain the viewport midpoint.
        let y = rect.minY < targetY && targetY < rect.maxY ? targetY : rect.midY
        let center = clip.convert(NSPoint(x: x, y: y), from: self)
        let proposedBounds = CGRect(x: center.x - clip.bounds.width / 2, y: center.y - clip.bounds.height / 2,
                                    width: clip.bounds.width, height: clip.bounds.height)
        clip.scroll(to: clip.constrainBoundsRect(proposedBounds).origin)
        scroll.reflectScrolledClipView(clip)
    }
}
