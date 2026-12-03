import AppKit
import SwiftUI

enum DesktopDividerTarget {
    case planner, money

    var accessibilityIdentifier: String {
        switch self {
        case .planner: "desktop.planner.split"
        case .money: "desktop.money.split"
        }
    }
}

struct DesktopDividerAnchor: NSViewRepresentable {
    let target: DesktopDividerTarget

    func makeNSView(context: Context) -> NSView { DesktopDividerAnchorView(target: target) }

    func updateNSView(_ view: NSView, context: Context) {}
}

private final class DesktopDividerAnchorView: NSView {
    let target: DesktopDividerTarget

    init(target: DesktopDividerTarget) {
        self.target = target
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct DesktopDividerGrip: NSViewRepresentable {
    let target: DesktopDividerTarget
    var isEnabled = true

    func makeNSView(context: Context) -> DesktopDividerGripView {
        DesktopDividerGripView(target: target, isEnabled: isEnabled)
    }

    func updateNSView(_ view: DesktopDividerGripView, context: Context) {
        view.isEnabled = isEnabled
        view.refreshSplitView()
    }

    static func dismantleNSView(_ view: DesktopDividerGripView, coordinator: ()) {
        view.disconnect()
    }
}

@MainActor
final class DesktopDividerGripView: NSView {
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { dragOffset = nil }
            updateCursorTrackingArea()
        }
    }

    let target: DesktopDividerTarget
    private(set) weak var splitView: NSSplitView?
    private var resizeObserver: NSObjectProtocol?
    private var cursorTrackingArea: NSTrackingArea?
    private var dragOffset: CGFloat?

    init(target: DesktopDividerTarget, isEnabled: Bool) {
        self.target = target
        self.isEnabled = isEnabled
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("desktop.divider-grip")
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
    }

    var gripRect: NSRect {
        guard let splitView, splitView.window === window, splitView.arrangedSubviews.count == 2 else { return .zero }
        let center = splitView.arrangedSubviews[0].frame.maxX + splitView.dividerThickness / 2
        let nativeRect = NSRect(x: center - 6, y: splitView.bounds.minY, width: 12, height: splitView.bounds.height)
        return convert(nativeRect, from: splitView).intersection(bounds)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { disconnect() }
        else { refreshSplitView() }
    }

    override func layout() {
        super.layout()
        refreshSplitView()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        refreshSplitView()
        let localPoint = convert(point, from: superview)
        return acceptsDividerInput && gripRect.contains(localPoint) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshSplitView()
    }

    func applyResizeCursor() {
        if #available(macOS 15, *) { NSCursor.columnResize.set() }
        else { NSCursor.resizeLeftRight.set() }
    }

    override func mouseDown(with event: NSEvent) {
        refreshSplitView()
        guard acceptsDividerInput, let splitView, splitView.arrangedSubviews.count == 2,
              gripRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        dragOffset = splitView.convert(event.locationInWindow, from: nil).x - splitView.arrangedSubviews[0].frame.maxX
        applyResizeCursor()
    }

    override func mouseDragged(with event: NSEvent) {
        guard acceptsDividerInput, let dragOffset, let splitView, splitView.window === window else { return }
        let position = splitView.convert(event.locationInWindow, from: nil).x - dragOffset
        splitView.setPosition(position, ofDividerAt: 0)
    }

    override func mouseUp(with event: NSEvent) { dragOffset = nil }

    func refreshSplitView() {
        guard window != nil else { return }
        if splitView?.window !== window {
            disconnect()
            var ancestor = superview
            while let candidate = ancestor {
                if let split = findSplit(in: candidate) {
                    splitView = split
                    split.setAccessibilityIdentifier(target.accessibilityIdentifier)
                    resizeObserver = NotificationCenter.default.addObserver(
                        forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated { self?.updateCursorTrackingArea() }
                    }
                    break
                }
                ancestor = candidate.superview
            }
        }
        updateCursorTrackingArea()
    }

    func disconnect() {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        splitView = nil
        dragOffset = nil
        updateCursorTrackingArea()
    }

    private var acceptsDividerInput: Bool {
        isEnabled && !isHiddenOrHasHiddenAncestor && window.map { $0.attachedSheet == nil } == true
    }

    private func updateCursorTrackingArea() {
        let rect = acceptsDividerInput ? gripRect.intersection(visibleRect) : .zero
        guard cursorTrackingArea?.rect != rect else { return }
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        cursorTrackingArea = nil
        guard !rect.isEmpty else { return }
        let area = NSTrackingArea(rect: rect, options: [.cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    private func findSplit(in view: NSView) -> NSSplitView? {
        if view === self { return nil }
        if let split = view as? NSSplitView, split.isVertical, split.arrangedSubviews.count == 2,
           hasTargetAnchor(in: split.arrangedSubviews[0]) { return split }
        return view.subviews.lazy.compactMap { self.findSplit(in: $0) }.first
    }

    private func hasTargetAnchor(in view: NSView) -> Bool {
        if let anchor = view as? DesktopDividerAnchorView { return anchor.target == target }
        if view is NSSplitView { return false }
        return view.subviews.contains(where: hasTargetAnchor)
    }
}
