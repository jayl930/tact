import AppKit
import DesignSystem
import Observation
import SwiftUI

/// Shows voice typing's pill at the bottom of the screen that has the keyboard, over whatever app is in front:
/// on every Space, over full screen apps, and also while Tact itself is hidden. It never takes the keyboard, and
/// a click beside the pill, or on one without buttons, reaches the app below.
///
/// The panel is see-through and always the same size. Only what is drawn in it moves (see `TypingPillView`), and
/// it is off the screen as soon as the pill has faded.
@MainActor
final class TypingPanelController {
    private let pill: TypingPill
    private let drawing = PillDrawing()
    /// Made when the pill first comes up: not everybody types by voice.
    private lazy var panel: TypingPanel = makePanel()
    private var stage = TypingPill.Stage.away
    /// The next step of a movement, once the one under way is over.
    private var next: Task<Void, Never>?
    /// Follow the pointer outside the panel while there is something to click.
    private var monitors: [Any] = []

    /// From the Dock, or the screen's edge, to the pill.
    private static let gap: CGFloat = 14

    init(pill: TypingPill) {
        self.pill = pill
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitScreen() }
        }
        follow()
    }

    private func makePanel() -> TypingPanel {
        let panel = TypingPanel()
        let container = LiveDrawerContainer()
        container.onPointer = { [weak self] in self?.followPointer() }
        let hosting = PillHostingView(rootView: TypingPillView(pill: pill, drawing: drawing))
        hosting.sizingOptions = []
        hosting.autoresizingMask = []
        hosting.frame = NSRect(origin: .zero, size: TypingPillView.canvas)
        container.addSubview(hosting)
        panel.contentView = container
        return panel
    }

    private func follow() {
        // What changes twice in one turn, like a note that makes way for the next dictation, counts as one.
        let stage = withObservationTracking { pill.stage } onChange: { [weak self] in
            // Told just before it changes.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.follow() }
            }
        }
        guard stage != self.stage else {
            return
        }
        self.stage = stage
        if stage == .away {
            leave()
        } else {
            show(stage)
        }
        if stage.hasButtons {
            startMonitors()
        } else {
            stopMonitors()
        }
        followPointer()
    }

    // MARK: Coming and going

    private func show(_ stage: TypingPill.Stage) {
        guard let place = Self.place else {
            return
        }
        next?.cancel()
        switch drawing.look.step {
        case .coming, .changed:
            drawing.look = PillLook(stage: stage, step: .changed)
        case .leaving where panel.frame == place:
            // Back from wherever it had got to.
            drawing.look = PillLook(stage: stage, step: .coming)
        case .waiting, .leaving:
            still {
                drawing.look = PillLook(stage: stage, step: .waiting)
                drawing.turn += 1
            }
            panel.setFrame(place, display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.orderFrontRegardless()
            // On the next turn, so the dot is there unseen first and its way has a start.
            then { [weak self] in self?.drawing.look.step = .coming }
        }
        announce(stage)
    }

    private func leave() {
        next?.cancel()
        // It was on its way to the screen and hasn't been seen.
        guard drawing.look.step != .waiting else {
            gone()
            return
        }
        drawing.look.step = .leaving
        then(after: Motion.pillOutSeconds) { [weak self] in self?.gone() }
    }

    /// Off the screen. The bars are stopped while it is still there: a view on no screen may not be updated, and
    /// would go on drawing them.
    private func gone() {
        still { drawing.look.step = .waiting }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderOut(nil)
    }

    /// Changes the drawing at once, with nothing on its way.
    private func still(_ change: () -> Void) {
        var atOnce = Transaction()
        atOnce.disablesAnimations = true
        withTransaction(atOnce, change)
    }

    /// Takes the next step after `seconds`, or on the next turn, instead of the one that waited.
    private func then(after seconds: TimeInterval = 0, _ step: @escaping @MainActor () -> Void) {
        next?.cancel()
        next = Task {
            if seconds > 0 {
                try? await Task.sleep(for: .seconds(seconds))
            }
            if !Task.isCancelled {
                step()
            }
        }
    }

    // MARK: The place

    /// The panel's place on the screen with the window that is typed into. The pill stays where it came up, so
    /// this only counts for a new one.
    private static var place: NSRect? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return nil
        }
        let size = TypingPillView.canvas
        // On whole points, so nothing in it is blurred.
        let x = (screen.frame.midX - size.width / 2).rounded()
        let y = (screen.visibleFrame.minY + gap).rounded() - TypingPillView.below
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Its screen may be gone, or have another size.
    private func fitScreen() {
        guard stage != .away, let place = Self.place else {
            return
        }
        panel.setFrame(place, display: true)
        followPointer()
    }

    // MARK: The pointer

    /// Lets the pointer through, except on a pill that has something to click.
    private func followPointer() {
        let size = stage.size
        let frame = NSRect(x: panel.frame.midX - size.width / 2, y: panel.frame.minY + TypingPillView.below,
                           width: size.width, height: size.height)
        let goesThrough = !stage.hasButtons || !frame.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents != goesThrough {
            panel.ignoresMouseEvents = goesThrough
        }
    }

    /// A panel that lets the pointer through isn't told where it is.
    private func startMonitors() {
        guard monitors.isEmpty else {
            return
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            MainActor.assumeIsolated { self?.followPointer() }
            return event
        }
        monitors = [global, local].compactMap(\.self)
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    // MARK: VoiceOver

    /// After what is being said, not in the middle of it.
    private func announce(_ stage: TypingPill.Stage) {
        guard let text = stage.spoken else {
            return
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }
}

/// The first click presses what is under it, instead of only bringing the panel to the front.
private final class PillHostingView: NSHostingView<TypingPillView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The pill's window. Not the live text's, which keeps every click for dragging it.
private final class TypingPanel: MenuBarPanel {
    override init() {
        super.init()
        // It stays where it is when Mission Control moves the windows, and isn't one to switch to.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Tact may be hidden, and mostly is behind the app that is typed into.
        canHide = false
        animationBehavior = .none
        // The pill is dark in light mode too, and its buttons light up as on a dark page.
        appearance = NSAppearance(named: .darkAqua)
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }

    /// It may lie over the Dock, where macOS would move it away from.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
