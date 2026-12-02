import AppKit
import SwiftUI

/// A temporary guide anchored to the live status item. The retained mini-panel
/// and its expanded-interface session have their usual owners.
@MainActor
final class OnboardingLaunchPresenter: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let didShow: () -> Void
    private var opening = false

    init(
        appPreferences: ApplicationPreferences,
        accessibilitySettings: AuroraAccessibilitySettings,
        openPanel: @escaping () -> Void,
        openDesktop: @escaping () -> Void,
        didShow: @escaping () -> Void
    ) {
        self.didShow = didShow
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView:
            OnboardingLaunchGuideView(
                openPanel: { [weak self] in
                    self?.dismiss()
                    openPanel()
                },
                openDesktop: { [weak self] in
                    self?.dismiss()
                    openDesktop()
                },
                dismiss: { [weak self] in self?.dismiss() }
            )
            .environmentObject(appPreferences)
            .environmentObject(accessibilitySettings)
            .environment(\.locale, appPreferences.language.locale)
        )
    }

    var ownsStatusItem: Bool { opening || popover.isShown }

    var window: NSWindow? {
        popover.isShown ? popover.contentViewController?.view.window : nil
    }

    func show(at item: NSStatusItem, appearance: NSAppearance?, animated: Bool) -> Bool {
        if popover.isShown { return true }
        guard item.isVisible, let button = item.button, button.visibleRect.contains(button.bounds),
              !button.bounds.isEmpty, let window = button.window, let screen = window.screen,
              window.occlusionState.contains(.visible) else { return false }
        // During status-item registration AppKit can supply a window before its
        // button gets a position in the menu bar. Reject that provisional anchor.
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard screen.frame.contains(anchor) else { return false }
        opening = true
        defer { opening = false }
        popover.appearance = appearance
        popover.animates = animated
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        return popover.isShown
    }

    func dismiss() {
        guard popover.isShown else { return }
        popover.close()
    }

    func popoverDidShow(_ notification: Notification) {
        // A popover anchored in the system menu bar does not automatically
        // become key, even when it contains controls.
        guard let window, window.isVisible else { return }
        if NSApp.isActive { window.makeKey() }
        didShow()
    }
}
