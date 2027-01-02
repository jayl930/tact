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
/// a tab at the screen's edge. It never takes the keyboard from the app in front. A drag also takes it to
/// another screen, which it then comes back to.
///
/// The panel or the tab is drawn in a see-through view as large as its canvas (`DrawerState.canvas`), and the
/// window around that is cut to what is on the screen. The canvas is only larger than what shows while
/// something slides in or out, so a drag moves nothing but the window. The pointer goes through the window
/// wherever nothing is drawn.
@MainActor
final class LiveDrawerController {
    struct Drag {
        let spot: DrawerSpot
        /// Where it began, took hold of a gliding window, or came to the screen it is on, and what was dragged
        /// was then.
        var pointer: NSPoint
        var frame: CGRect
        /// The screen it began on, by its number.
        let screenNumber: CGDirectDisplayID?
        var hasMoved = false
    }

    let window = LiveDrawerPanel()
    private let container = LiveDrawerContainer()
    private let hosting: NSView
    private let button = LiveDrawerButton()
    let drawer = LiveDrawer()
    private let model: AppModel
    /// The screen whose menu bar was used last.
    private let iconScreen: () -> NSScreen?
    /// The bar or the tab was used: whatever hangs from the menu bar goes, as for a click anywhere else.
    private let onUse: () -> Void
    /// The screen it is on, by its number: the object changes when screens come and go.
    private var screenNumber: CGDirectDisplayID?
    var geometry = DrawerGeometry(screen: .zero, menuBar: 0)
    /// Where the panel or the tab is on the screen, or is on its way to.
    var frame = CGRect.zero
    /// It belongs on the screen now.
    var isWanted = false
    var drag: Drag?
    /// The window is on its way to its place after a drag.
    private var isGliding = false
    /// The next step of a movement, once the one under way is over.
    private var next: Task<Void, Never>?
    /// Follow the pointer while it is over an empty part of the window.
    var monitors: [Any] = []
    /// The cursor is one of an edge.
    var hasEdgeCursor = false
    /// Sets it again once the pointer rests on the edge.
    var cursorAgain: Task<Void, Never>?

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
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepCursor() }
        }
        follow()
    }

    /// Kept for the next recording, folded or not.
    private var place: DrawerPlace {
        get { model.settings.drawerPlace }
        set { model.settings.drawerPlace = newValue }
    }

    var isOpen: Bool { !place.isFolded }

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

    /// The menu bar was used on this screen: the live text goes there too, unless it was dragged to one that
    /// is there.
    func use(_ screen: NSScreen?) {
        guard keptScreen == nil, let number = screen?.displayNumber, number != screenNumber else {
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
            // The fade lets every click through. Here the ones on what fades are taken.
            followPointer()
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
        window.ignoresMouseEvents = false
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
        // From where it is, also in the middle of a glide.
        frame = drawnFrame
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
        settle()
    }

    /// The same, where it is now.
    private func settle() {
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
        drag = Drag(spot: spot, pointer: pointer, frame: frame, screenNumber: screenNumber)
    }

    private func dragged() {
        guard var drag, isWanted else {
            return
        }
        let pointer = NSEvent.mouseLocation
        if !drag.hasMoved {
            guard isEdge(drag.spot) || hypot(pointer.x - drag.pointer.x, pointer.y - drag.pointer.y) >= Self.dragDistance else {
                return
            }
            if isGliding {
                // It went on since the press. The drag takes it from here, not from where it was going.
                drag.pointer = pointer
                drag.frame = drawnFrame
            }
            drag.hasMoved = true
            self.drag = drag
            beginDrag(drag)
        }
        let x = pointer.x - drag.pointer.x, y = pointer.y - drag.pointer.y
        switch drag.spot {
        case let .edges(edges):
            // A quick drag is ahead of the window for a moment, over the app in front, which sets its own.
            BackgroundCursor.set(edges.cursor)
            let resized = geometry.resized(drag.frame, edges, x: x, y: y)
            guard resized != frame else {
                return
            }
            frame = resized
            keepSide()
            cutWindow()
        case .tab:
            move(to: geometry.movedTab(drag.frame, x: x, y: y), pointer: pointer)
        case .bar, .panel:
            move(to: geometry.moved(drag.frame, x: x, y: y), pointer: pointer)
            // Not the copy above: on another screen the drag began anew.
            let isPushedOut = geometry.isPushedOut(frame, from: self.drag?.frame ?? drag.frame)
            if drawer.state.isPushedOut != isPushedOut {
                drawer.state.isPushedOut = isPushedOut
            }
        }
    }

    /// The pointer moves this far before it drags, in points. An edge follows it at once.
    private static let dragDistance: CGFloat = 5

    private func isEdge(_ spot: DrawerSpot) -> Bool {
        if case .edges = spot {
            return true
        }
        return false
    }

    private func beginDrag(_ drag: Drag) {
        next?.cancel()
        stopGliding()
        frame = drag.frame
        keepSide()
        // It may still be coming in.
        settle()
        still {
            drawer.state.isHeld = true
            drawer.isResizing = isEdge(drag.spot)
        }
        if !isEdge(drag.spot) {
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
            keepScreen(of: drag)
            place = geometry.place(ofTab: frame, size: place.size)
            glide()
        case .bar, .panel:
            keepScreen(of: drag)
            if geometry.isPushedOut(frame, from: drag.frame) {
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

    /// It belongs to the screen the pointer is on. On a new one the drag goes on from where it has come to.
    private func move(to moved: CGRect, pointer: NSPoint) {
        let screens = NSScreen.screens
        let frames = screens.map(\.frame)
        moveWindow(to: geometry.visible(moved, on: frames))
        guard let index = DrawerGeometry.screen(at: pointer, among: frames), screens[index].displayNumber != screenNumber else {
            return
        }
        screenNumber = screens[index].displayNumber
        geometry = geometry(of: screens[index])
        drag?.pointer = pointer
        drag?.frame = frame
        keepSide()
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

    /// Where it is on the screen now. `frame` is where a glide ends, and until then only the window is on its way:
    /// AppKit sets its frame at every step.
    var drawnFrame: CGRect {
        isGliding ? frame.offsetBy(dx: window.frame.minX - canvas.minX, dy: window.frame.minY - canvas.minY) : frame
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
    /// The screen a drag left it on last, while that is connected.
    private var keptScreen: NSScreen? {
        guard let id = model.settings.drawerScreenID else {
            return nil
        }
        return NSScreen.screens.first { $0.displayID == id }
    }

    /// The screen a drag left it on, or else the one it is on now, or the main one when that is gone.
    private var currentGeometry: DrawerGeometry? {
        let screens = NSScreen.screens
        guard let screen = keptScreen ?? screens.first(where: { $0.displayNumber == screenNumber })
            ?? iconScreen() ?? NSScreen.main ?? screens.first else {
            return nil
        }
        screenNumber = screen.displayNumber
        return geometry(of: screen)
    }

    private func geometry(of screen: NSScreen) -> DrawerGeometry {
        // The menu bar's height, also while it is hidden: Presentation Mode must not move the panel.
        let menuBar = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let open = DrawerGeometry.openSides(of: screen.frame, among: NSScreen.screens.map(\.frame))
        return DrawerGeometry(screen: screen.frame, menuBar: menuBar, open: open)
    }

    /// The drag took it to this screen: it comes back here whenever that is connected. One that stayed on its
    /// screen chose none, so the live text goes on following the menu bar.
    private func keepScreen(of drag: Drag) {
        guard drag.screenNumber != screenNumber || model.settings.drawerScreenID != nil else {
            return
        }
        // Nil for a screen without an ID: the one kept before isn't where it was put last.
        model.settings.drawerScreenID = NSScreen.screens.first { $0.displayNumber == screenNumber }?.displayID
    }

    /// The screen under a drag is as it was. macOS also tells of changes that are none here, like a Dock that
    /// hides, and they must not end it.
    private var dragGoesOn: Bool {
        guard drag?.hasMoved == true, let screen = NSScreen.screens.first(where: { $0.displayNumber == screenNumber }) else {
            return false
        }
        return geometry(of: screen) == geometry
    }

    /// Another screen, or one that has another size or neighbor: it is there at once, and a drag is over.
    private func fitScreen() {
        guard isWanted, window.isVisible, !dragGoesOn, let current = currentGeometry, current != geometry else {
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

extension NSScreen {
    /// The same screen has the same number for as long as it is connected.
    fileprivate var displayNumber: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The same one each time the screen is connected, also after a restart. Its number isn't.
    fileprivate var displayID: String? {
        guard let displayNumber, let id = CGDisplayCreateUUIDFromDisplayID(displayNumber)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, id) as String?
    }
}
