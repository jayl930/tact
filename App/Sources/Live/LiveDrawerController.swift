import AppKit
import DesignSystem
import Observation
import SwiftUI
import TactCore

/// How the live text's drawer is drawn right now, for its view. The controller moves it.
@MainActor
@Observable
final class LiveDrawer {
    var geometry: DrawerGeometry
    var state = DrawerState()

    init(geometry: DrawerGeometry) {
        self.geometry = geometry
    }
}

/// Live text at the edge of the screen: a handle that is there while Tact records a meeting whose switch
/// is on, and the panel it pulls out. A click opens and closes it, never the pointer alone, and dragging
/// takes it up, down and to the other side. It never takes the keyboard from the app in front.
///
/// Built like the popover (see StatusItemController): the drawer is drawn in a see-through view of a fixed
/// size, and the window around it is cut to what shows, bigger before it opens and smaller after it has
/// closed. While it is open the pointer goes through the window wherever nothing is drawn.
@MainActor
final class LiveDrawerController {
    /// Where a drag began.
    private struct Drag {
        var pointer: NSPoint
        /// How high up the middle of the handle was.
        var middle: CGFloat
        var wasOpen: Bool
        var hasMoved = false
    }

    private let window = LiveDrawerPanel()
    private let container = LiveDrawerContainer()
    private let hosting: NSView
    private let handle = LiveHandleView()
    private let drawer: LiveDrawer
    private let model: AppModel
    /// The screen whose menu bar was used last.
    private let iconScreen: () -> NSScreen?
    /// The handle was used: whatever hangs from the menu bar goes, as for a click anywhere else.
    private let onUse: () -> Void
    /// The screen the drawer is on, by its number: the object changes when screens come and go.
    private var screenNumber: CGDirectDisplayID?
    /// It belongs on the screen now.
    private var isWanted = false
    private var isOpen = false
    private var drag: Drag?
    /// The window is on its way to the edge after a drag.
    private var isGliding = false
    /// The next step of a movement, once the one under way is over.
    private var next: Task<Void, Never>?
    /// Follow the pointer outside the window while the panel is there.
    private var monitors: [Any] = []

    init(model: AppModel, iconScreen: @escaping () -> NSScreen?, onUse: @escaping () -> Void) {
        self.model = model
        self.iconScreen = iconScreen
        self.onUse = onUse
        let drawer = LiveDrawer(geometry: DrawerGeometry(screen: .zero, menuBar: 0, place: model.settings.drawerPlace))
        self.drawer = drawer
        let hosting = NSHostingView(rootView: LiveDrawerView()
            .environment(drawer)
            .environment(model.live)
            .environment(model.recorder))
        hosting.sizingOptions = []
        hosting.autoresizingMask = []
        self.hosting = hosting
        container.addSubview(hosting)
        container.addSubview(handle)
        window.contentView = container
        // It would show in a shared screen or a recording of it, with what others say.
        window.sharingType = model.settings.capturesLiveText ? .readOnly : .none
        container.onPointer = { [weak self] in self?.followPointer() }
        handle.onDown = { [weak self] in self?.pressed(at: $0) }
        handle.onDrag = { [weak self] in self?.dragged(to: $0) }
        handle.onUp = { [weak self] in self?.released() }
        handle.onPress = { [weak self] in self?.toggle() }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitScreen() }
        }
        follow()
    }

    // MARK: Coming and going

    /// Shows the handle while a recording runs whose meeting, the one it started as, has live text on.
    private func follow() {
        let wanted = withObservationTracking {
            guard model.recorder.active != nil, [.recording, .paused].contains(model.recorder.state) else {
                return false
            }
            return model.switches.showsLive(in: model.recorder.startedAs)
        } onChange: { [weak self] in
            // Told just before it changes.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.follow() }
            }
        }
        guard wanted != isWanted else {
            return
        }
        isWanted = wanted
        if wanted {
            show()
        } else {
            hide()
        }
    }

    /// The menu bar was used on this screen: the drawer goes there too.
    func use(_ screen: NSScreen?) {
        guard let number = screen?.displayNumber, number != screenNumber else {
            return
        }
        screenNumber = number
        fitScreen()
    }

    private func show() {
        next?.cancel()
        window.finishFadingOut()
        if !window.isVisible {
            screenNumber = iconScreen()?.displayNumber ?? screenNumber
            guard let geometry = currentGeometry else {
                return
            }
            // Always closed at first, whatever it was in the last recording.
            still {
                drawer.geometry = geometry
                drawer.state.stage = .away
            }
            cutWindow()
            hosting.layoutSubtreeIfNeeded()
            window.orderFrontRegardless()
        }
        // On the next turn, so it is drawn past the edge first and its way has a start.
        then { [weak self] in
            self?.drawer.state.stage = .closed
            self?.then(after: Motion.drawerSeconds) { self?.rest() }
        }
    }

    private func hide() {
        next?.cancel()
        isOpen = false
        let isLoose = drag != nil || isGliding
        drag = nil
        guard window.isVisible else {
            return
        }
        guard Motion.drawer != nil, !isLoose else {
            window.fadeOut { [weak self] in self?.gone() }
            return
        }
        drawer.state.showsPanel = false
        drawer.state.stage = .away
        then(after: Motion.drawerSeconds) { [weak self] in
            self?.window.orderOut(nil)
            self?.gone()
        }
    }

    /// Off the screen: nothing is left of it for the next recording.
    private func gone() {
        stopGliding()
        stopMonitors()
        still { drawer.state = DrawerState() }
    }

    // MARK: Opening

    private func toggle() {
        guard isWanted, drag == nil else {
            return
        }
        onUse()
        if isOpen {
            close()
        } else {
            open()
        }
    }

    private func open() {
        guard isWanted, !isOpen else {
            return
        }
        stopGliding()
        isOpen = true
        still {
            drawer.state.stage = .closed
            drawer.state.hasPanel = true
        }
        cutWindow()
        hosting.layoutSubtreeIfNeeded()
        startMonitors()
        // On the next turn, so the panel is there unseen first and its way has a start.
        then { [weak self] in
            self?.drawer.state.stage = .open
            self?.drawer.state.showsPanel = true
            self?.followPointer()
        }
    }

    private func close() {
        isOpen = false
        drawer.state.showsPanel = false
        placeHandle()
        followPointer()
        guard Motion.drawer != nil else {
            // With Reduce Motion nothing slides: the panel fades, and then the handle is back at the edge.
            then(after: Motion.drawerInSeconds) { [weak self] in self?.rest() }
            return
        }
        drawer.state.stage = .closed
        then(after: Motion.drawerSeconds) { [weak self] in self?.rest() }
    }

    /// At the edge with only the handle, and the window cut to it.
    private func rest() {
        guard !isOpen else {
            return
        }
        stopMonitors()
        still {
            drawer.state.stage = .closed
            drawer.state.hasPanel = false
            drawer.state.showsPanel = false
        }
        cutWindow()
        followPointer()
    }

    // MARK: Dragging

    private func pressed(at pointer: NSPoint) {
        let middle = isGliding ? window.frame.midY : drawer.geometry.closedHandle.midY
        drag = Drag(pointer: pointer, middle: middle, wasOpen: isOpen)
    }

    private func dragged(to pointer: NSPoint) {
        guard var drag, isWanted else {
            return
        }
        let isFirst = !drag.hasMoved
        if isFirst {
            guard hypot(pointer.x - drag.pointer.x, pointer.y - drag.pointer.y) >= Self.dragDistance else {
                return
            }
            drag.hasMoved = true
            self.drag = drag
        }
        let frame = drawer.geometry.draggedHandle(x: pointer.x, y: drag.middle + pointer.y - drag.pointer.y)
        guard isFirst else {
            window.setFrameOrigin(frame.origin)
            return
        }
        // The panel is away while its handle is dragged.
        next?.cancel()
        stopGliding()
        stopMonitors()
        isOpen = false
        still {
            drawer.state.stage = .closed
            drawer.state.hasPanel = false
            drawer.state.showsPanel = false
            drawer.state.isHeld = true
        }
        setWindow(frame, showing: drawer.geometry.closedHandle)
        window.ignoresMouseEvents = false
    }

    private func released() {
        guard let drag else {
            return
        }
        self.drag = nil
        guard drag.hasMoved else {
            toggle()
            return
        }
        let place = drawer.geometry.place(droppedAt: window.frame)
        model.settings.drawerPlace = place
        still {
            drawer.geometry.place = place
            drawer.state.isHeld = false
        }
        isGliding = Motion.drawer != nil
        setWindow(window.frame, showing: drawer.geometry.closedHandle)
        if isGliding {
            glide(to: drawer.geometry.closedHandle)
        }
        then(after: isGliding ? Motion.drawerSeconds : 0) { [weak self] in
            self?.isGliding = false
            self?.rest()
            if drag.wasOpen {
                self?.open()
            }
        }
    }

    /// The pointer moves this far before it drags, in points.
    private static let dragDistance: CGFloat = 5

    /// Only the window moves, with the handle in it.
    private func glide(to frame: NSRect) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.drawerSeconds
            context.timingFunction = Motion.drawerCurve
            window.animator().setFrame(frame, display: true)
        }
    }

    /// Stops the window where it is.
    private func stopGliding() {
        guard isGliding else {
            return
        }
        isGliding = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = .zero
            window.animator().setFrame(window.frame, display: true)
        }
    }

    // MARK: The window

    /// The drawer on the screen it is on now, or on the main one when that is gone.
    private var currentGeometry: DrawerGeometry? {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.displayNumber == screenNumber }) ?? iconScreen() ?? NSScreen.main ?? screens.first else {
            return nil
        }
        screenNumber = screen.displayNumber
        // The menu bar's height, also while it is hidden: Presentation Mode must not move the handle.
        let menuBar = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        return DrawerGeometry(screen: screen.frame, menuBar: menuBar, place: model.settings.drawerPlace)
    }

    /// Another screen, or one that has another size: the drawer is there at once, as open as it was.
    private func fitScreen() {
        guard isWanted, window.isVisible, let geometry = currentGeometry, geometry != drawer.geometry else {
            return
        }
        next?.cancel()
        stopGliding()
        drag = nil
        still {
            drawer.geometry = geometry
            drawer.state.stage = isOpen ? .open : .closed
            drawer.state.hasPanel = isOpen
            drawer.state.showsPanel = isOpen
            drawer.state.isHeld = false
        }
        cutWindow()
        if !isOpen {
            stopMonitors()
        }
        followPointer()
    }

    /// As big as what is in it: the handle, or the handle and the panel with its shadow.
    private func cutWindow() {
        let frame = drawer.geometry.window(isOpen: drawer.state.hasPanel)
        setWindow(frame, showing: frame)
    }

    /// `shown`: the part of the drawer's place on the screen that is seen in the window. While the handle
    /// is dragged that is where it came from.
    private func setWindow(_ frame: CGRect, showing shown: CGRect) {
        let canvas = drawer.geometry.canvas
        hosting.frame = NSRect(x: canvas.minX - shown.minX, y: shown.maxY - canvas.maxY, width: canvas.width, height: canvas.height)
        window.setFrame(frame, display: true)
        placeHandle()
    }

    /// The part of the window that takes a click for the handle: where the handle is or is on its way to.
    private func placeHandle() {
        guard drag?.hasMoved != true, !isGliding else {
            handle.frame = container.bounds
            return
        }
        let frame = isOpen ? drawer.geometry.openHandle : drawer.geometry.closedHandle
        handle.frame = NSRect(x: frame.minX - window.frame.minX, y: window.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        handle.isOpen = isOpen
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

    // MARK: The pointer

    /// Lights the handle under the pointer, and lets the pointer through where the window is empty.
    private func followPointer() {
        guard window.isVisible, !window.isFadingOut, drag?.hasMoved != true else {
            return
        }
        let pointer = NSEvent.mouseLocation
        let geometry = drawer.geometry
        let isOnHandle = (isOpen ? geometry.openHandle : geometry.closedHandle).contains(pointer)
        if drawer.state.isHeld != isOnHandle {
            drawer.state.isHeld = isOnHandle
        }
        let goesThrough = drawer.state.hasPanel && !isOnHandle && !(isOpen && geometry.openPanel.contains(pointer))
        if window.ignoresMouseEvents != goesThrough {
            window.ignoresMouseEvents = goesThrough
        }
    }

    /// A window that lets the pointer through isn't told where it is.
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
}

extension NSScreen {
    /// The same screen has the same number for as long as it is connected.
    fileprivate var displayNumber: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
