import AppKit
import SwiftUI

/// The menu bar icon and its panel. The icon is the Tact mark in every state: recording stays discreet.
/// A borderless panel instead of NSPopover, so there is no anchor arrow.
///
/// The panel never changes size while it is open. It reaches from the icon down to the bottom of the
/// screen and is see-through; the popover is drawn at its top by SwiftUI, which grows and shrinks it in
/// the same animation as everything inside it. Resizing the window itself, frame by frame, let the
/// content lag a frame behind the window's edge, so the top jumped down and back.
@MainActor
final class StatusItemController: NSObject, NSWindowDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel = MenuBarPanel()
    private let model: AppModel
    private let popoverModel: PopoverModel
    private var localMonitor: Any?
    private var globalMonitor: Any?
    /// Top centre of the panel, just under the icon.
    private var anchor = NSPoint.zero
    /// Clicking the icon while open first takes key focus away; this stops that click reopening it.
    private var closedAt = Date.distantPast
    /// Where the popover is drawn in the panel, in SwiftUI's top-down window coordinates.
    private var contentFrame = CGRect.zero
    /// Fading out after `closePopover`; it is ordered out at the end.
    private var fadingOut = false

    init(model: AppModel, popover popoverModel: PopoverModel, actions: AppActions) {
        self.model = model
        self.popoverModel = popoverModel
        super.init()
        popoverModel.reopen = { [weak self] in self?.show() }
        if let button = item.button {
            let image = NSImage(named: "MenuBarIcon")
            image?.isTemplate = true
            image?.size = NSSize(width: 18, height: 18)
            button.image = image
            button.setAccessibilityLabel("Tact")
            button.target = self
            button.action = #selector(toggle)
        }
        var follow: (CGRect) -> Void = { _ in }
        let root = PopoverRoot { follow($0) }
            .environment(model)
            .environment(model.settings)
            .environment(model.library)
            .environment(model.recorder)
            .environment(model.presentation)
            .environment(model.queue)
            .environment(model.models)
            .environment(popoverModel)
            .environment(\.appActions, actions)
        let hosting = NSHostingController(rootView: root)
        // The panel keeps the size `pin` gives it; the content never resizes it.
        hosting.sizingOptions = []
        panel.contentViewController = hosting
        panel.delegate = self
        follow = { [weak self] frame in
            self?.contentFrame = frame
        }
    }

    @objc private func toggle() {
        if panel.isVisible {
            closePopover()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            show()
        }
    }

    func show() {
        if fadingOut {
            finishClosing()
        }
        guard !panel.isVisible, let button = item.button, let buttonWindow = button.window else {
            return
        }
        popoverModel.prepare()
        let iconFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        // A small gap under the menu bar itself (not just the icon, which can be shorter than the
        // bar), like the system's own menus.
        anchor = NSPoint(x: iconFrame.midX, y: min(buttonWindow.frame.minY, iconFrame.minY) - 5)
        pin(screen: buttonWindow.screen)
        panel.contentViewController?.view.layoutSubtreeIfNeeded()
        NSApp.activate()
        popoverModel.isOpen = false
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        // Nothing starts focused: the meeting name only takes the cursor when clicked.
        panel.makeFirstResponder(nil)
        // On the next turn, so the closed state is drawn first and the opening has a start.
        DispatchQueue.main.async { [popoverModel] in
            withAnimation(PopoverRoot.opening) { popoverModel.isOpen = true }
        }
        startMonitors()
    }

    func closePopover() {
        guard panel.isVisible, !fadingOut else {
            return
        }
        stopMonitors()
        closedAt = Date()
        model.recorder.clearError()
        fadingOut = true
        panel.ignoresMouseEvents = true
        withAnimation(PopoverRoot.closing) { popoverModel.isOpen = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.finishClosing()
            }
        }
    }

    private func finishClosing() {
        guard fadingOut else {
            return
        }
        fadingOut = false
        panel.orderOut(nil)
        popoverModel.isOpen = false
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
    }

    /// Hangs the panel from the icon, inside the screen, tall enough for the popover at its largest.
    /// The popover's shadow is drawn inside the panel, so the panel is wider than the popover by
    /// `PopoverRoot.margin` on each side and starts `PopoverRoot.topMargin` above it.
    private func pin(screen: NSScreen?) {
        let margin = PopoverRoot.margin
        let width = PopoverRoot.width + margin * 2
        let top = anchor.y + PopoverRoot.topMargin
        var x = anchor.x - width / 2
        var bottom = anchor.y - 720
        if let visible = (screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, visible.minX + 8 - margin), visible.maxX - width + margin - 8)
            bottom = visible.minY
        }
        panel.setFrame(NSRect(x: x, y: bottom, width: width, height: top - bottom), display: true)
    }

    /// A click on the see-through part of the panel, below or beside the popover. macOS usually lets
    /// those through to what is underneath (and the global monitor closes the popover); this is for
    /// when it doesn't.
    private func isOutsidePopover(_ event: NSEvent) -> Bool {
        guard event.window === panel, !contentFrame.isEmpty else {
            return false
        }
        let point = event.locationInWindow
        let topDown = CGPoint(x: point.x, y: panel.frame.height - point.y)
        return !contentFrame.contains(topDown)
    }

    func windowDidResignKey(_ notification: Notification) {
        closePopover()
    }

    /// Arrow keys and trackpad swipes switch meetings; Esc closes the people picker, then the popover.
    private func startMonitors() {
        stopMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            // Only a Bool crosses the isolation boundary; NSEvent isn't Sendable.
            let consumed = MainActor.assumeIsolated {
                guard let self, self.panel.isVisible, event.window === self.panel else {
                    return false
                }
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    guard self.isOutsidePopover(event) else {
                        return false
                    }
                    self.closePopover()
                    return true
                }
                if event.type == .keyDown, event.keyCode == 53 {
                    if self.popoverModel.pickerShown {
                        withAnimation(LauncherView.fold) { self.popoverModel.pickerShown = false }
                    } else {
                        self.closePopover()
                    }
                    return true
                }
                return self.popoverModel.handle(event)
            }
            return consumed ? nil : event
        }
        // Clicks on other status items don't take key focus away, so watch for them too.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePopover() }
        }
    }

    private func stopMonitors() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        localMonitor = nil
        globalMonitor = nil
    }
}

/// Borderless, shadowed panel that can take keyboard focus (for arrow keys and the search field).
final class MenuBarPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        // The popover draws its own shadow: the window's would outline the whole see-through panel.
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
}

extension AppSettings.Appearance {
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
