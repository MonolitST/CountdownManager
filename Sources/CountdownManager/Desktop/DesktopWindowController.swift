import AppKit
import SwiftUI
import CountdownCore

private final class DesktopWindow: NSWindow {
    private weak var activeMoneyPlot: MoneyChartPointerInput.InputView?
    private var ownsMoneyPlotGesture = false

    override func sendEvent(_ event: NSEvent) {
        if routeMoneyPlotGesture(event) { return }
        if event.type == .leftMouseDown { endDateEditingOutsidePicker(at: event.locationInWindow) }
        super.sendEvent(event)
        switch event.type {
        case .mouseMoved, .mouseEntered, .cursorUpdate:
            guard isKeyWindow, attachedSheet == nil else { return }
            // SwiftUI's cursor handling can replace a cursor set by a hosted view during dispatch.
            // Apply the grip cursor after the native event, only when the grip owns this point.
            (desktopHitTest(at: mouseLocationOutsideOfEventStream) as? DesktopDividerGripView)?.applyResizeCursor()
        default:
            break
        }
    }

    override func resignKey() {
        cancelMoneyPlotGesture()
        super.resignKey()
    }

    private func routeMoneyPlotGesture(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            cancelMoneyPlotGesture()
            let target = moneyPlotLeavingDateEditor(at: event.locationInWindow)
            ownsMoneyPlotGesture = target != nil
            guard let plot = target else { return false }
            activeMoneyPlot = plot
            plot.mouseDown(with: event)
            return true
        case .leftMouseDragged, .leftMouseUp:
            guard ownsMoneyPlotGesture else { return false }
            if event.type == .leftMouseUp { ownsMoneyPlotGesture = false }
            guard let plot = activeMoneyPlot, plot.window === self, isKeyWindow, attachedSheet == nil else {
                cancelMoneyPlotGesture()
                return true
            }
            if event.type == .leftMouseUp {
                activeMoneyPlot = nil
                plot.mouseUp(with: event)
            } else {
                plot.mouseDragged(with: event)
            }
            return true
        default:
            return false
        }
    }

    private func cancelMoneyPlotGesture() {
        activeMoneyPlot?.cancelPointerGesture()
        activeMoneyPlot = nil
    }

    private func moneyPlotLeavingDateEditor(at location: NSPoint) -> MoneyChartPointerInput.InputView? {
        guard isKeyWindow, attachedSheet == nil, let editor = firstResponder as? NSDatePicker,
              let plot = desktopHitTest(at: location) as? MoneyChartPointerInput.InputView else { return nil }
        // An active date segment can first hand focus back to its SwiftUI host.
        // After that handoff, keep this one pointer sequence with the hit-tested plot.
        makeFirstResponder(plot)
        if firstResponder !== editor, firstResponder !== plot {
            makeFirstResponder(plot)
        }
        return firstResponder === plot ? plot : nil
    }

    private func endDateEditingOutsidePicker(at location: NSPoint) {
        guard isKeyWindow, attachedSheet == nil, let picker = firstResponder as? NSDatePicker,
              !picker.bounds.contains(picker.convert(location, from: nil)), desktopHitTest(at: location) != nil else { return }
        // End native segment editing before AppKit dispatches the same click to the next control.
        makeFirstResponder(nil)
    }

    private func desktopHitTest(at location: NSPoint) -> NSView? {
        guard let contentView else { return nil }
        let point = contentView.superview?.convert(location, from: nil) ?? location
        return contentView.hitTest(point)
    }
}

@MainActor
final class DesktopWindowController: NSWindowController, NSWindowDelegate {
    static let minimumContentSize = NSSize(width: 960, height: 640)
    private static let initialContentSize = NSSize(width: 1140, height: 760)

    private let hostingController: NSHostingController<DesktopRootView>
    private let editorSession: EventEditorSession
    private let didRestore: () -> Void
    private let didHide: () -> Void
    private var pasteAction: (() -> Void)?

    init(
        rootView: DesktopRootView,
        editorSession: EventEditorSession,
        didRestore: @escaping () -> Void = {},
        didHide: @escaping () -> Void = {}
    ) {
        self.editorSession = editorSession
        self.didRestore = didRestore
        self.didHide = didHide
        hostingController = NSHostingController(rootView: rootView)
        // The hosted view supplies the agreed minimum. Leave the actual window
        // bounds to AppKit so an intrinsic fitting pass cannot move controls offscreen.
        hostingController.sizingOptions = [.minSize]
        let window = DesktopWindow(
            contentRect: NSRect(origin: .zero, size: Self.initialContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppText.string("app.name")
        window.identifier = NSUserInterfaceItemIdentifier("desktop.window")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        hostingController.rootView.registerPasteAction = { [weak self] action in self?.pasteAction = action }
        window.contentViewController = hostingController
        window.acceptsMouseMovedEvents = true
        window.contentMinSize = Self.minimumContentSize
        window.setContentSize(Self.initialContentSize)
        window.delegate = self
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @objc func paste(_ sender: Any?) {
        guard window?.isKeyWindow == true, window?.attachedSheet == nil else { return }
        pasteAction?()
    }

    func show() {
        guard let window else { return }
        if NSApp.activationPolicy() != .regular {
            let changedPolicy = NSApp.setActivationPolicy(.regular)
            DiagnosticLog.shared.record("desktop.promote regular-policy=\(changedPolicy)")
        }
        DiagnosticLog.shared.record("desktop.show")
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard !editorSession.desktopIsPresented, !editorSession.subtaskTransferIsSaving else { return }
        window?.close()
    }

    var canHideForPanel: Bool {
        !editorSession.desktopIsPresented && !editorSession.subtaskTransferIsSaving
            && window?.isVisible == true && window?.isMiniaturized == false && window?.attachedSheet == nil
    }

    func restoreFocusAfterFailedPanelPresentation() {
        guard let window, NSApp.isActive, window.isVisible, window.isOnActiveSpace,
              window.attachedSheet == nil, !window.isKeyWindow else { return }
        window.makeKeyAndOrderFront(nil)
    }

    func hideForPanel(afterPresenting presentPanel: () -> Bool) -> Bool {
        guard canHideForPanel, let window else { return false }
        guard presentPanel() else {
            restoreFocusAfterFailedPanelPresentation()
            return false
        }
        if editorSession.subtaskTransfer?.surface == .desktop { editorSession.endSubtaskTransfer() }
        window.orderOut(nil)
        didHide()
        DiagnosticLog.shared.record("desktop.hide-for-panel")
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !editorSession.desktopIsPresented && !editorSession.subtaskTransferIsSaving
    }

    func windowWillClose(_ notification: Notification) {
        if editorSession.subtaskTransfer?.surface == .desktop { editorSession.endSubtaskTransfer() }
        didHide()
        DiagnosticLog.shared.record("desktop.close")
    }

    func windowDidMiniaturize(_ notification: Notification) {
        didHide()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        didRestore()
    }
}
