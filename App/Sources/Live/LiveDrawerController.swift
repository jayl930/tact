import AppKit
import DesignSystem
import Observation
import SwiftUI
import TactCore

/// How the live text is drawn right now, for its view. The controller changes it.
@MainActor
@Observable
final class LiveDrawer {
    var state = DrawerState()
    /// An edge of the panel is being dragged.
    var isResizing = false
}

/// Live text on the screen: a panel that floats over everything while Tact records a meeting whose switch
/// is on. A drag takes it anywhere, a drag of its edges changes its size, and the bar beside it folds it into
/// a tab at the screen's edge. It never takes the keyboard from the app in front.
///
/// The panel or the tab is drawn in a see-through view as large as its canvas (`DrawerState.canvas`), and the
/// window around that is cut to what is on the screen. The canvas is only larger than what shows while
/// something slides in or out, so a drag moves nothing but the window. The pointer goes through the window
/// wherever nothing is drawn.
@MainActor
final class LiveDrawerController {
    /// What the pointer can be on.
    private enum Spot: Equatable {
        case tab, bar, panel
        case edges(DrawerEdges)
    }

    private struct Drag {
        let spot: Spot
        /// Where it began, and what was dragged was then.
        let pointer: NSPoint
        let frame: CGRect
        var hasMoved = false
    }

    private let window = LiveDrawerPanel()
    private let container = LiveDrawerContainer()
    private let hosting: NSView
    private let button = LiveDrawerButton()
    private let drawer = LiveDrawer()
    private let model: AppModel
    /// The screen whose menu bar was used last.
    private let iconScreen: () -> NSScreen?
    /// The bar or the tab was used: whatever hangs from the menu bar goes, as for a click anywhere else.
    private let onUse: () -> Void
    /// The screen it is on, by its number: the object changes when screens come and go.
    private var screenNumber: CGDirectDisplayID?
    private var geometry = DrawerGeometry(screen: .zero, menuBar: 0)
    /// Where the panel or the tab is on the screen, or is on its way to.
    private var frame = CGRect.zero
    /// It belongs on the screen now.
    private var isWanted = false
    private var drag: Drag?
    /// The window is on its way to its place after a drag.
    private var isGliding = false
    /// The next step of a movement, once the one under way is over.
    private var next: Task<Void, Never>?
    /// Follow the pointer while it is over an empty part of the window.
    private var monitors: [Any] = []
    /// The cursor is one of an edge.
    private var hasEdgeCursor = false

    init(model: AppModel, iconScreen: @escaping () -> NSScreen?, onUse: @escaping () -> Void) {
        self.model = model
        self.iconScreen = iconScreen
        self.onUse = onUse
        let hosting = NSHostingView(rootView: LiveDrawerView()
            .environment(drawer)
            .environment(model.live)
            .environment(model.recorder))
        hosting.sizingOptions = []
        hosting.autoresizingMask = []
        self.hosting = hosting
        container.addSubview(hosting)
        container.addSubview(button)
        window.contentView = container
        // It would show in a shared screen or a recording of it, with what others say.
        window.sharingType = model.settings.capturesLiveText ? .readOnly : .none
        container.onPointer = { [weak self] in self?.followPointer() }
        window.onDown = { [weak self] in self?.pressed() }
        window.onDrag = { [weak self] in self?.dragged() }
        window.onUp = { [weak self] in self?.released() }
        button.onPress = { [weak self] in self?.toggle() }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitScreen() }
        }
        follow()
    }

    /// Kept for the next recording, folded or not.
    private var place: DrawerPlace {
        get { model.settings.drawerPlace }
        set { model.settings.drawerPlace = newValue }
    }

    private var isOpen: Bool { !place.isFolded }

    // MARK: Coming and going

    /// Shows it while a recording runs whose meeting, the one it started as, has live text on.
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

    /// The menu bar was used on this screen: the live text goes there too.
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
        }
        guard let current = currentGeometry else {
            return
        }
        geometry = current
        present()
        window.orderFrontRegardless()
    }

    private func hide() {
        next?.cancel()
        let isLoose = drag?.hasMoved == true || isGliding
        endDrag()
        showCursor(nil)
        guard window.isVisible else {
            return
        }
        guard Motion.drawer != nil, !isLoose, drawer.state.isOut else {
            window.fadeOut { [weak self] in self?.gone() }
            return
        }
        leave { [weak self] in
            self?.window.orderOut(nil)
            self?.gone()
        }
    }

    /// Off the screen: nothing is left of it for the next recording, and nothing draws the text.
    private func gone() {
        stopGliding()
        stopMonitors()
        showCursor(nil)
        still { drawer.state = DrawerState() }
    }

    // MARK: Folding

    private func toggle() {
        guard isWanted, drag == nil else {
            return
        }
        onUse()
        if isOpen {
            fold()
        } else {
            place.isFolded = false
            present()
        }
    }

    /// The panel leaves by the nearer edge, and its tab comes in there, at the height of its middle.
    private func fold() {
        place = geometry.place(of: geometry.inside(frame), isFolded: true)
        leave { [weak self] in self?.present() }
    }

    /// Brings in the panel, or the tab when it is folded, from the edge of its side.
    private func present() {
        stopGliding()
        takePlace()
        still {
            drawer.state.way = geometry.way(of: frame)
            drawer.state.isOut = false
            drawer.state.isShown = false
            drawer.state.isHeld = false
            drawer.state.isOnBar = false
        }
        cutWindow()
        // On the next turn, so it is drawn past the edge first and its way has a start.
        then { [weak self] in
            self?.drawer.state.isOut = true
            self?.drawer.state.isShown = true
            self?.followPointer()
            self?.then(after: Motion.drawerSeconds) { self?.rest() }
        }
    }

    /// Takes what is there past the edge, and goes on with `done`. With Reduce Motion it only fades.
    private func leave(_ done: @escaping @MainActor () -> Void) {
        stopGliding()
        guard Motion.drawer != nil else {
            drawer.state.isShown = false
            followPointer()
            then(after: Motion.drawerInSeconds, done)
            return
        }
        still { drawer.state.way = geometry.way(of: frame) }
        cutWindow()
        then { [weak self] in
            self?.drawer.state.isOut = false
            self?.drawer.state.isShown = false
            self?.followPointer()
            self?.then(after: Motion.drawerSeconds, done)
        }
    }

    /// In its place, with nothing on its way and the window cut to what shows.
    private func rest() {
        stopGliding()
        takePlace()
        still {
            drawer.state.way = 0
            drawer.state.isOut = true
            drawer.state.isShown = true
        }
        cutWindow()
        followPointer()
    }

    /// The panel or the tab, where it was put.
    private func takePlace() {
        frame = isOpen ? geometry.panel(at: place) : geometry.tab(at: place)
        still {
            drawer.state.part = isOpen ? .panel : .tab
            drawer.state.side = geometry.side(of: frame)
            drawer.state.isPushedOut = false
        }
    }

    // MARK: Dragging

    private func pressed() {
        let pointer = NSEvent.mouseLocation
        guard let spot = self.spot(at: pointer) else {
            return
        }
        drag = Drag(spot: spot, pointer: pointer, frame: frame)
    }

    private func dragged() {
        guard var drag, isWanted else {
            return
        }
        let pointer = NSEvent.mouseLocation
        let x = pointer.x - drag.pointer.x, y = pointer.y - drag.pointer.y
        if !drag.hasMoved {
            guard isEdge(drag.spot) || hypot(x, y) >= Self.dragDistance else {
                return
            }
            drag.hasMoved = true
            self.drag = drag
            beginDrag(drag.spot)
        }
        switch drag.spot {
        case let .edges(edges):
            // A quick drag is ahead of the window for a moment, over the app in front, which sets its own.
            edges.cursor.set()
            let resized = geometry.resized(drag.frame, edges, x: x, y: y)
            guard resized != frame else {
                return
            }
            frame = resized
            keepSide()
            cutWindow()
        case .tab:
            moveWindow(to: geometry.movedTab(drag.frame, x: x, y: y))
        case .bar, .panel:
            moveWindow(to: geometry.moved(drag.frame, x: x, y: y))
            let isPushedOut = geometry.isPushedOut(frame)
            if drawer.state.isPushedOut != isPushedOut {
                drawer.state.isPushedOut = isPushedOut
            }
        }
    }

    /// The pointer moves this far before it drags, in points. An edge follows it at once.
    private static let dragDistance: CGFloat = 5

    private func isEdge(_ spot: Spot) -> Bool {
        if case .edges = spot {
            return true
        }
        return false
    }

    private func beginDrag(_ spot: Spot) {
        next?.cancel()
        // It may still be coming in.
        rest()
        still {
            drawer.state.isHeld = true
            drawer.isResizing = isEdge(spot)
        }
        if !isEdge(spot) {
            // All of the canvas, also past the screen: from here on only the window moves.
            setWindow(canvas)
        }
    }

    private func released() {
        guard let drag else {
            return
        }
        endDrag()
        guard drag.hasMoved else {
            if drag.spot == .bar || drag.spot == .tab {
                toggle()
            }
            return
        }
        switch drag.spot {
        case .edges:
            place = geometry.place(of: frame)
            rest()
        case .tab:
            place = geometry.place(ofTab: frame, size: place.size)
            glide()
        case .bar, .panel:
            if geometry.isPushedOut(frame) {
                fold()
            } else {
                place = geometry.place(of: geometry.inside(frame))
                glide()
            }
        }
    }

    private func endDrag() {
        drag = nil
        if drawer.isResizing {
            still { drawer.isResizing = false }
        }
    }

    /// Only the window moves, with all that is in it.
    private func moveWindow(to moved: CGRect) {
        guard moved != frame else {
            return
        }
        frame = moved
        window.setFrameOrigin(canvas.origin)
        keepSide()
    }

    /// The bar is on the panel's inner side, also while that changes.
    private func keepSide() {
        let side = geometry.side(of: frame)
        if drawer.state.side != side {
            drawer.state.side = side
            placeButton()
        }
    }

    /// From where it was let go of to its place.
    private func glide() {
        let start = frame
        takePlace()
        guard frame != start, Motion.drawer != nil else {
            rest()
            return
        }
        isGliding = true
        let end = canvas
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.drawerSeconds
            context.timingFunction = Motion.drawerCurve
            window.animator().setFrame(end, display: true)
        }
        then(after: Motion.drawerSeconds) { [weak self] in
            self?.isGliding = false
            self?.rest()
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
}

// MARK: The window

extension LiveDrawerController {
    /// The screen it is on now, or the main one when that is gone.
    private var currentGeometry: DrawerGeometry? {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.displayNumber == screenNumber }) ?? iconScreen() ?? NSScreen.main ?? screens.first else {
            return nil
        }
        screenNumber = screen.displayNumber
        // The menu bar's height, also while it is hidden: Presentation Mode must not move the panel.
        let menuBar = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        return DrawerGeometry(screen: screen.frame, menuBar: menuBar)
    }

    /// Another screen, or one that has another size: it is there at once, and a drag is over.
    private func fitScreen() {
        guard isWanted, window.isVisible, let current = currentGeometry, current != geometry else {
            return
        }
        next?.cancel()
        endDrag()
        geometry = current
        rest()
    }

    /// All that the panel or the tab is drawn in, on the screen.
    private var canvas: CGRect { drawer.state.canvas(around: frame) }

    /// As big as what shows of the canvas.
    private func cutWindow() {
        setWindow(geometry.onScreen(canvas))
    }

    private func setWindow(_ cut: CGRect) {
        let canvas = canvas
        hosting.frame = NSRect(x: canvas.minX - cut.minX, y: cut.maxY - canvas.maxY, width: canvas.width, height: canvas.height)
        // What is drawn takes its new size in the same frame as the window.
        hosting.layoutSubtreeIfNeeded()
        window.setFrame(cut, display: true)
        placeButton()
    }

    private func placeButton() {
        let isPanel = drawer.state.part == .panel
        let spot = isPanel ? geometry.bar(beside: frame) : frame
        button.isOpen = isPanel
        button.frame = NSRect(x: spot.minX - window.frame.minX, y: window.frame.maxY - spot.maxY, width: spot.width, height: spot.height)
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
}

// MARK: The pointer

extension LiveDrawerController {
    /// What is at a point of the screen; nil where the window is empty, and while it leaves.
    private func spot(at point: NSPoint) -> Spot? {
        let state = drawer.state
        guard isWanted, state.isOut, state.isShown, (state.part == .panel) == isOpen else {
            return nil
        }
        guard state.part == .panel else {
            return frame.contains(point) ? .tab : nil
        }
        if geometry.bar(beside: frame).contains(point) {
            return .bar
        }
        if let edges = DrawerGeometry.edges(of: frame, at: point) {
            return .edges(edges)
        }
        return frame.contains(point) ? .panel : nil
    }

    /// Shows what the pointer can take hold of, and lets it through where the window is empty.
    private func followPointer() {
        guard drag == nil else {
            return
        }
        guard window.isVisible, !window.isFadingOut else {
            showCursor(nil)
            return
        }
        let pointer = NSEvent.mouseLocation
        let spot = self.spot(at: pointer)
        let isHeld = spot != nil && spot != .tab
        if drawer.state.isHeld != isHeld {
            drawer.state.isHeld = isHeld
        }
        if drawer.state.isOnBar != (spot == .bar) {
            drawer.state.isOnBar = spot == .bar
        }
        showCursor(spot, isOutside: spot == nil)
        let goesThrough = spot == nil && window.frame.contains(pointer)
        if window.ignoresMouseEvents != goesThrough {
            window.ignoresMouseEvents = goesThrough
        }
        // A window that lets the pointer through isn't told where it is. Everywhere else it is, and then
        // nothing has to listen to every move of the pointer.
        if goesThrough {
            startMonitors()
        } else {
            stopMonitors()
        }
    }

    /// Set again at every move on an edge: the app in front may have set its own meanwhile.
    ///
    /// Tact may set it from the background only while it is on an edge. AppKit sets the arrow when the pointer
    /// leaves the window, and over the text of the app in front that arrow would stay.
    private func showCursor(_ spot: Spot?, isOutside: Bool = false) {
        if case let .edges(edges)? = spot {
            BackgroundCursor.allow(true)
            edges.cursor.set()
            hasEdgeCursor = true
        } else if hasEdgeCursor {
            hasEdgeCursor = false
            if isOutside {
                // The app in front may have set its own by now, and the arrow must not replace it.
                BackgroundCursor.allow(false)
            }
            NSCursor.arrow.set()
            BackgroundCursor.allow(false)
        }
    }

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
