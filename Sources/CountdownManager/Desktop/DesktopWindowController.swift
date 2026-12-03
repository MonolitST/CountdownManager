import AppKit
import SwiftUI
import CountdownCore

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
        let window = NSWindow(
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

    func hideForPanel(afterPresenting presentPanel: () -> Bool) -> Bool {
        guard !editorSession.desktopIsPresented, !editorSession.subtaskTransferIsSaving,
              let window, window.attachedSheet == nil else { return false }
        guard presentPanel() else {
            if NSApp.isActive, window.isVisible, window.isOnActiveSpace, !window.isKeyWindow {
                window.makeKeyAndOrderFront(nil)
            }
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
