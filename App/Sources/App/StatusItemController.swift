import AppKit
import SwiftUI

/// The menu bar icon and its panel. The icon is the Tact mark in every state: recording stays discreet.
/// A borderless panel instead of NSPopover, so there is no anchor arrow.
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
    /// The content's latest height, as the SwiftUI root reports it.
    private var contentHeight: CGFloat = 0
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
        var follow: (CGFloat) -> Void = { _ in }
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
        // The panel's height follows the content in `fit`, animated, instead of jumping to the end size.
        hosting.sizingOptions = []
        panel.contentViewController = hosting
        panel.delegate = self
        follow = { [weak self] height in
            self?.fit(height: height)
        }
    }

    /// Moves the bottom edge to the content's new height over the same time as the popover's own
    /// animations, keeping the top under the icon.
    private func fit(height: CGFloat) {
        contentHeight = height
        guard panel.isVisible, abs(panel.frame.height - height) > 0.5 else {
            return
        }
        let frame = NSRect(x: panel.frame.minX, y: anchor.y - height, width: panel.frame.width, height: height)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.panel.invalidateShadow()
            }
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
        anchor = NSPoint(x: iconFrame.midX, y: iconFrame.minY - 4)
        panel.contentViewController?.view.layoutSubtreeIfNeeded()
        pin(size: NSSize(width: 300, height: contentHeight > 0 ? contentHeight : panel.frame.height), screen: buttonWindow.screen)
        NSApp.activate()
        // Fades in over 0.12 s and out over 0.15 s, like a system menu (R1Motion).
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        // Nothing starts focused: the meeting name only takes the cursor when clicked.
        panel.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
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
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
    }

    /// Keeps the panel hanging from the icon, inside the screen, whatever its height.
    private func pin(size: NSSize, screen: NSScreen?) {
        var x = anchor.x - size.width / 2
        if let visible = (screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        panel.setFrame(NSRect(x: x, y: anchor.y - size.height, width: size.width, height: size.height), display: true)
    }

    // The panel grows and shrinks with its SwiftUI content; keep the top edge fixed.
    func windowDidResize(_ notification: Notification) {
        guard panel.isVisible, abs(panel.frame.maxY - anchor.y) > 0.5 else {
            return
        }
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: anchor.y))
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) {
        closePopover()
    }

    /// Arrow keys and trackpad swipes switch meetings; Esc closes the people picker, then the popover.
    private func startMonitors() {
        stopMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            // Only a Bool crosses the isolation boundary; NSEvent isn't Sendable.
            let consumed = MainActor.assumeIsolated {
                guard let self, self.panel.isVisible, event.window === self.panel else {
                    return false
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
        hasShadow = true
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
