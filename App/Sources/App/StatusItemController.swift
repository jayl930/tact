import AppKit
import DesignSystem
import SwiftUI

/// The menu bar icon and its panel. The icon is the Tact mark in every state: recording stays discreet.
/// A borderless panel instead of NSPopover, so there is no anchor arrow.
///
/// The popover is drawn by SwiftUI at the top of a see-through view as tall as the screen allows, and
/// SwiftUI grows and shrinks it in the same animation as everything inside it. That view hangs from the
/// top of a flipped container, so the panel around it can be cut to the popover's size at once (bigger
/// before it grows, smaller after it has shrunk) without the content moving or being laid out again.
/// Animating the window's frame instead let the content lag a frame behind the window's edge, so the
/// top jumped down and back.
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
    private var hosting: NSView?
    private var retainedHosting: NSViewController?
    /// The hosting view's height: from just above the popover to the bottom of the screen.
    private var fullHeight: CGFloat = 720
    /// Cuts the panel down once the popover has finished shrinking.
    private var shrink: DispatchWorkItem?
    /// The popover opened, or has closed.
    var onOpenChange: ((Bool) -> Void)?

    init(model: AppModel, popover popoverModel: PopoverModel, updates: Updates, actions: AppActions) {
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
            .environment(model.access)
            .environment(model.queue)
            .environment(model.models)
            .environment(model.neuralEngine)
            .environment(popoverModel)
            .environment(updates)
            .environment(\.appActions, actions)
        let hosting = NSHostingController(rootView: root)
        // The panel's size never comes from the content; see `fit`.
        hosting.sizingOptions = []
        hosting.view.autoresizingMask = []
        let container = FlippedView()
        container.addSubview(hosting.view)
        panel.contentView = container
        self.hosting = hosting.view
        retainedHosting = hosting
        panel.delegate = self
        follow = { [weak self] frame in
            self?.contentFrame = frame
            self?.fit()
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
        panel.finishFadingOut()
        guard !panel.isVisible, let (spot, screen) = iconSpot else {
            return
        }
        popoverModel.prepare()
        // A small gap under the menu bar itself (not just the icon, which can be shorter than the
        // bar), like the system's own menus.
        anchor = NSPoint(x: spot.x, y: spot.y - 2)
        pin(screen: screen)
        hosting?.layoutSubtreeIfNeeded()
        NSApp.activate()
        popoverModel.isOpen = false
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        // Nothing starts focused: the meeting name only takes the cursor when clicked.
        panel.makeFirstResponder(nil)
        // The popover may have been measured while the panel was out (fit skips that), so the panel
        // takes its size now. The old opening grew the popover, which measured it again on screen and
        // hid this; a fade alone does not, and the first opening was cut in half.
        fit()
        // On the next turn, so the closed state is drawn first and the opening has a start.
        DispatchQueue.main.async { [weak self, popoverModel] in
            self?.fit()
            withAnimation(Motion.menuIn) { popoverModel.isOpen = true }
        }
        startMonitors()
        onOpenChange?(true)
    }

    /// Under the middle of the icon, at the menu bar's lower edge, and the screen that is on.
    var iconSpot: (point: NSPoint, screen: NSScreen?)? {
        guard let button = item.button, let window = button.window else {
            return nil
        }
        // For a moment after Tact starts, macOS has the icon at the screen's lower edge without a height, or below
        // it. What hangs from it opens at the end of the menu bar then: down there nobody would see it.
        if let screen = NSScreen.main,
           window.frame.isEmpty || NSScreen.screens.allSatisfy({ window.frame.midY < $0.frame.minY }) {
            return (NSPoint(x: screen.visibleFrame.maxX, y: screen.visibleFrame.maxY), screen)
        }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        return (NSPoint(x: icon.midX, y: min(window.frame.minY, icon.minY)), window.screen)
    }

    func closePopover() {
        guard panel.isVisible, !panel.isFadingOut else {
            return
        }
        endTyping()
        stopMonitors()
        closedAt = Date()
        model.recorder.clearError()
        panel.fadeOut { [weak self] in
            self?.popoverModel.closed()
            self?.onOpenChange?(false)
        }
    }

    /// What is being typed in the popover is kept, with the syllable that isn't finished.
    func endTyping() {
        editor?.endComposing()
        popoverModel.question?.keepPicks()
    }

    /// The text that is being typed in the popover.
    private var editor: NSTextView? { panel.firstResponder as? NSTextView }

    /// Hangs the panel from the icon, inside the screen. The popover's shadow is drawn inside the
    /// panel, so the panel is wider than the popover by `PopoverRoot.margin` on each side and starts
    /// `PopoverRoot.topMargin` above it.
    private func pin(screen: NSScreen?) {
        let margin = PopoverRoot.margin
        let width = PopoverRoot.width + margin * 2
        let top = anchor.y + PopoverRoot.topMargin
        var x = anchor.x - width / 2
        fullHeight = 720
        if let visible = (screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, visible.minX + 8 - margin), visible.maxX - width + margin - 8)
            fullHeight = top - visible.minY
        }
        hosting?.frame = NSRect(x: 0, y: 0, width: width, height: fullHeight)
        shrink?.cancel()
        let height = wantedHeight
        panel.setFrame(NSRect(x: x, y: top - height, width: width, height: height), display: true)
    }

    /// The popover and its shadow, and no more, so a click below it reaches what is underneath.
    private var wantedHeight: CGFloat {
        contentFrame.isEmpty ? fullHeight : min(fullHeight, contentFrame.maxY + PopoverRoot.margin + 8)
    }

    /// Called with the popover's end size as soon as it starts to change. Growing: the panel takes the
    /// new size at once, so nothing is cut off. Shrinking: only after the animation, for the same reason.
    private func fit() {
        guard panel.isVisible else {
            return
        }
        shrink?.cancel()
        let height = wantedHeight
        if height > panel.frame.height + 0.5 {
            setHeight(height)
        } else if height < panel.frame.height - 0.5 {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.setHeight(height) }
            }
            shrink = work
            // The fold, and a little more.
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.foldSeconds + 0.1, execute: work)
        }
    }

    private func setHeight(_ height: CGFloat) {
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
    }

    /// A click on the see-through edge of the panel, where the popover's shadow is.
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
                self.popoverModel.question?.use()
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    guard self.isOutsidePopover(event) else {
                        // A click on a button doesn't end that by itself.
                        self.editor?.endComposing()
                        return false
                    }
                    self.closePopover()
                    return true
                }
                if event.type == .keyDown, event.keyCode == 53 {
                    // The input method is composing: this Esc ends that, the next one closes.
                    if self.editor?.hasMarkedText() == true {
                        return false
                    }
                    let cards = self.popoverModel.frontCards
                    if cards.pickerShown {
                        cards.closePicker()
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

/// Lays its subviews out from the top, so the hosting view stays put when the panel's height changes.
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Borderless panel that can take keyboard focus (for arrow keys and the search field).
class MenuBarPanel: NSPanel {
    /// Ends the fade that is going on; nil when none is.
    private var fadedOut: (() -> Void)?
    /// Counts the fades, so one that was cut short can't end the next.
    private var fades = 0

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

    var isFadingOut: Bool { fadedOut != nil }

    /// Fades the whole panel out and takes it off the screen; `completion` runs once it is gone.
    func fadeOut(_ completion: @escaping () -> Void) {
        fadedOut = completion
        fades += 1
        let fade = fades
        ignoresMouseEvents = true
        // On the next turn. Once the people picker has been open, AppKit times a fade started in this
        // turn from when the popover last came to rest, so a second later it was over before it showed
        // and the panel was simply gone. Why only the picker does this is not known.
        DispatchQueue.main.async { [weak self] in
            // Shown again in between.
            guard let self, isFadingOut, fade == fades else {
                return
            }
            // Only the panel fades. Fading what is inside it as well made the two multiply, so it was
            // nearly gone halfway through.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.menuOutSeconds
                context.timingFunction = Motion.menuOutCurve
                self.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    if let self, fade == self.fades {
                        self.finishFadingOut()
                    }
                }
            }
        }
    }

    /// Gone at once, for one that is shown again.
    func finishFadingOut() {
        guard let completion = fadedOut else {
            return
        }
        fadedOut = nil
        orderOut(nil)
        alphaValue = 1
        ignoresMouseEvents = false
        completion()
    }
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
