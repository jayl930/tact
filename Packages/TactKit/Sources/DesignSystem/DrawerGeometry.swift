import CoreGraphics

/// Edges of the live text's panel, one or the two of a corner that a drag moves, or sides of a screen.
public struct DrawerEdges: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let left = DrawerEdges(rawValue: 1)
    public static let right = DrawerEdges(rawValue: 2)
    public static let top = DrawerEdges(rawValue: 4)
    public static let bottom = DrawerEdges(rawValue: 8)
}

/// What of the live text the pointer can be on.
public enum DrawerSpot: Equatable, Sendable {
    case tab, bar, panel
    case edges(DrawerEdges)
}

/// Where the live text's panel, the bar beside it and its tab can be on a screen, in the screen's own
/// coordinates (from the bottom up). Everything is on whole points, as windows are.
public struct DrawerGeometry: Equatable, Sendable {
    /// The panel's size: at first, and the least and the most it can be.
    public static let usual = CGSize(width: 300, height: 232)
    public static let least = CGSize(width: 220, height: 88)
    public static let most = CGSize(width: 640, height: 520)
    public static let tab = CGSize(width: 20, height: 56)
    /// The box around the bar that takes the pointer; the bar itself is much thinner.
    public static let bar = CGSize(width: 18, height: 68)
    /// How far the bar's box reaches over the panel's edge, so there is no gap between them.
    static let overlap: CGFloat = 1
    /// Between the panel and the screen's edges.
    static let inset: CGFloat = 8
    /// The panel goes to its margin when it is let go of or dragged this near.
    static let snap: CGFloat = 16
    /// Pushed further than this past a side of the screen, the panel folds.
    static let pushed: CGFloat = 50
    /// The least of the panel that stays on the screen while it is pushed out.
    static let remains: CGFloat = 30
    /// The least room between the tab and the highest and lowest place of the panel.
    static let tabInset: CGFloat = 4
    /// How far past the screen's edge something goes that leaves.
    static let gap: CGFloat = 12
    /// How far around an edge a drag takes hold of it, on both sides.
    static let reach: CGFloat = 5

    public var screen: CGRect
    /// The height of the menu bar, there or hidden.
    public var menuBar: CGFloat
    /// The sides where another screen goes on. A drag crosses them, so nothing is held back or folds there.
    public var open: DrawerEdges

    public init(screen: CGRect, menuBar: CGFloat, open: DrawerEdges = []) {
        self.screen = screen
        self.menuBar = menuBar
        self.open = open
    }

    /// All the panel may cover.
    private var area: CGRect {
        let bottom = screen.minY + Self.inset
        let top = (screen.maxY - menuBar - Self.inset).rounded(.down)
        return CGRect(x: screen.minX + Self.inset, y: bottom, width: max(0, screen.width - Self.inset * 2), height: max(0, top - bottom))
    }

    // MARK: The panel

    public func panel(at place: DrawerPlace) -> CGRect {
        let size = CGSize(width: min(place.size.width.rounded(), area.width), height: min(place.size.height.rounded(), area.height))
        let x = area.minX + (area.width - size.width) * CGFloat(place.across)
        let y = switch place.height {
        case let .panel(part): area.maxY - size.height - (area.height - size.height) * CGFloat(part)
        case let .tab(part): tabMiddle(part) - size.height / 2
        }
        return inside(CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size))
    }

    /// The place of a panel that is there now.
    public func place(of panel: CGRect, isFolded: Bool = false) -> DrawerPlace {
        let across = area.width - panel.width
        let down = area.height - panel.height
        return DrawerPlace(
            across: across > 0 ? Double((panel.minX - area.minX) / across) : 0,
            height: .panel(down > 0 ? Double((area.maxY - panel.maxY) / down) : 0),
            size: panel.size,
            isFolded: isFolded
        )
    }

    /// The side a panel or a tab is nearer to.
    public func side(of frame: CGRect) -> DrawerPlace.Side {
        frame.midX < screen.midX ? .left : .right
    }

    /// The bar's box, on the panel's inner side.
    public func bar(beside panel: CGRect) -> CGRect {
        let x = side(of: panel) == .right ? panel.minX - Self.bar.width + Self.overlap : panel.maxX - Self.overlap
        return CGRect(x: x, y: panel.midY - Self.bar.height / 2, width: Self.bar.width, height: Self.bar.height)
    }

    /// The same panel with none of it outside.
    public func inside(_ panel: CGRect) -> CGRect {
        CGRect(
            x: panel.minX.clamped(area.minX, area.maxX - panel.width),
            y: panel.minY.clamped(area.minY, area.maxY - panel.height),
            width: panel.width, height: panel.height
        )
    }

    // MARK: Dragging the panel

    /// A panel dragged from `start`. It goes to its margin near an edge, and only sideways past the screen, but
    /// anywhere past an open side.
    public func moved(_ start: CGRect, x: CGFloat, y: CGFloat) -> CGRect {
        let low = CGPoint(x: limit(area.minX, .left), y: limit(area.minY, .bottom))
        let high = CGPoint(x: limit(area.maxX - start.width, .right), y: limit(area.maxY - start.height, .top))
        let left = limit(screen.minX - start.width + Self.remains, .left), right = limit(screen.maxX - Self.remains, .right)
        return CGRect(
            x: snapped(held(start.minX + x, from: start.minX, left, right), from: start.minX, low.x, high.x),
            y: snapped(held(start.minY + y, from: start.minY, low.y, high.y), from: start.minY, low.y, high.y),
            width: start.width, height: start.height
        )
    }

    /// How far a drag goes at `side`: to `value`, or without an end where that side is open.
    private func limit(_ value: CGFloat, _ side: DrawerEdges) -> CGFloat {
        guard open.contains(side) else {
            return value
        }
        return side == .left || side == .bottom ? -.infinity : .infinity
    }

    /// Within its limits. What comes from another screen can start outside them: it may stay there, so it
    /// doesn't jump, but goes no further.
    private func held(_ value: CGFloat, from start: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        value.rounded().clamped(min(low, start), max(high, start))
    }

    /// A dragged panel or tab that can be seen on one of `screens`. A screen beside this one may cover only a
    /// part of the open side, and past the rest of it there is nothing: there some of it stays on this one.
    public func visible(_ frame: CGRect, on screens: [CGRect]) -> CGRect {
        let width = min(Self.remains, frame.width), height = min(Self.remains, frame.height)
        let isVisible = screens.contains { other in
            let shown = other.intersection(frame)
            return shown.width >= width && shown.height >= height
        }
        guard !isVisible else {
            return frame
        }
        return CGRect(
            x: frame.minX.clamped(screen.minX - frame.width + width, screen.maxX - width),
            y: frame.minY.clamped(screen.minY - frame.height + height, screen.maxY - height),
            width: frame.width, height: frame.height
        )
    }

    /// `snap` from the margin on the inside, and as far from the screen's edge on the outside. A panel that is
    /// taken hold of on the outside, on its way in, isn't pulled there: it would jump.
    private func snapped(_ value: CGFloat, from start: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        let outside = Self.snap + Self.inset
        if value > low - outside, value < low + Self.snap {
            return start > low - outside && start < low ? value : low
        }
        if value > high - Self.snap, value < high + outside {
            return start > high && start < high + outside ? value : high
        }
        return value
    }

    /// Far enough past a side of the screen to fold when it is let go of. Past an open side it never is.
    ///
    /// Where a drag comes from a wider screen it can start that far out, and nobody pushed it there. So it also
    /// has to be further out than at its `start`, and by more than a hand strays.
    public func isPushedOut(_ panel: CGRect, from start: CGRect) -> Bool {
        panel.minX < min(limit(screen.minX - Self.pushed, .left), start.minX - Self.snap)
            || panel.maxX > max(limit(screen.maxX + Self.pushed, .right), start.maxX + Self.snap)
    }

    /// The edges that a drag from `point` moves, or none. The corners reach further in than the edges, the
    /// one with the mark in it the furthest.
    public static func edges(of panel: CGRect, at point: CGPoint) -> DrawerEdges? {
        let left = point.x - panel.minX, right = panel.maxX - point.x
        let top = panel.maxY - point.y, bottom = point.y - panel.minY
        guard min(left, right, top, bottom) >= -reach else {
            return nil
        }
        if max(bottom, right) < 17 {
            return [.bottom, .right]
        }
        if max(bottom, left) < 13 {
            return [.bottom, .left]
        }
        if max(top, left) < 13 {
            return [.top, .left]
        }
        if max(top, right) < 9 {
            return [.top, .right]
        }
        let edges: [(edge: DrawerEdges, distance: CGFloat)] = [(.left, left), (.right, right), (.top, top), (.bottom, bottom)]
        return edges.first { $0.distance < reach }?.edge
    }

    /// A panel whose `edges` are dragged from `start`. The other edges stay where they are.
    public func resized(_ start: CGRect, _ edges: DrawerEdges, x: CGFloat, y: CGFloat) -> CGRect {
        var frame = start
        if edges.contains(.right) {
            frame.size.width = length(start.width + x, Self.least.width, Self.most.width, room: area.maxX - start.minX)
        } else if edges.contains(.left) {
            frame.size.width = length(start.width - x, Self.least.width, Self.most.width, room: start.maxX - area.minX)
            frame.origin.x = start.maxX - frame.width
        }
        if edges.contains(.top) {
            frame.size.height = length(start.height + y, Self.least.height, Self.most.height, room: area.maxY - start.minY)
        } else if edges.contains(.bottom) {
            frame.size.height = length(start.height - y, Self.least.height, Self.most.height, room: start.maxY - area.minY)
            frame.origin.y = start.maxY - frame.height
        }
        return frame
    }

    /// Never more than there is room for, also where that is less than the least.
    private func length(_ wanted: CGFloat, _ least: CGFloat, _ most: CGFloat, room: CGFloat) -> CGFloat {
        min(wanted.rounded().clamped(least, most), room)
    }

    // MARK: The tab

    /// The middle of the tab, from the bottom up: as low and as high as it goes.
    private var tabRange: (low: CGFloat, high: CGFloat) {
        let room = Self.tabInset + Self.tab.height / 2
        let low = area.minY + room
        return (low, max(low, area.maxY - room))
    }

    private func tabMiddle(_ part: Double) -> CGFloat {
        tabRange.high - (tabRange.high - tabRange.low) * CGFloat(part)
    }

    /// The tab of a folded panel: at the edge that is nearer, as high up as the panel's middle.
    public func tab(at place: DrawerPlace) -> CGRect {
        let panel = panel(at: place)
        let wanted = switch place.height {
        case .panel: panel.midY
        case let .tab(part): tabMiddle(part)
        }
        let middle = wanted.clamped(tabRange.low, tabRange.high).rounded()
        let x = side(of: panel) == .right ? screen.maxX - Self.tab.width : screen.minX
        return CGRect(x: x, y: middle - Self.tab.height / 2, width: Self.tab.width, height: Self.tab.height)
    }

    /// A tab dragged from `start`, anywhere on the screen and past its open sides.
    public func movedTab(_ start: CGRect, x: CGFloat, y: CGFloat) -> CGRect {
        let half = start.height / 2
        return CGRect(
            x: held(start.minX + x, from: start.minX, limit(screen.minX, .left), limit(screen.maxX - start.width, .right)),
            y: held(start.minY + y, from: start.minY, limit(tabRange.low - half, .bottom), limit(tabRange.high - half, .top)),
            width: start.width, height: start.height
        )
    }

    /// Where a tab that is let go of belongs: the side it is nearer to, at that height. The panel opens there.
    public func place(ofTab tab: CGRect, size: CGSize) -> DrawerPlace {
        let span = tabRange.high - tabRange.low
        return DrawerPlace(
            across: side(of: tab) == .left ? 0 : 1,
            height: .tab(span > 0 ? Double((tabRange.high - tab.midY) / span) : 0),
            size: size,
            isFolded: true
        )
    }

    // MARK: Coming and going

    /// How far a panel or a tab goes until nothing of it is on the screen: to the right this is more than 0.
    public func way(of frame: CGRect) -> CGFloat {
        side(of: frame) == .right ? screen.maxX - frame.minX + Self.gap : screen.minX - frame.maxX - Self.gap
    }

    /// The part of `canvas` that is on the screen, for the window.
    public func onScreen(_ canvas: CGRect) -> CGRect {
        let shown = canvas.intersection(screen)
        return shown.isEmpty ? canvas : shown
    }
}

// MARK: The pointer

extension DrawerGeometry {
    /// What is at `point` of a panel or a tab at `frame`, or nil beside it. The bar lies over the panel's edge.
    public func spot(at point: CGPoint, on part: DrawerState.Part, frame: CGRect) -> DrawerSpot? {
        guard part == .panel else {
            return frame.contains(point) ? .tab : nil
        }
        if bar(beside: frame).contains(point) {
            return .bar
        }
        if let edges = Self.edges(of: frame, at: point) {
            return .edges(edges)
        }
        return frame.contains(point) ? .panel : nil
    }
}

// MARK: Several screens

extension DrawerGeometry {
    /// The sides of `screen` that another one continues: it touches that side and is beside some of it.
    public static func openSides(of screen: CGRect, among screens: [CGRect]) -> DrawerEdges {
        var open: DrawerEdges = []
        for other in screens where other != screen {
            if min(other.maxY, screen.maxY) > max(other.minY, screen.minY) {
                if touch(other.maxX, screen.minX) {
                    open.insert(.left)
                }
                if touch(other.minX, screen.maxX) {
                    open.insert(.right)
                }
            }
            if min(other.maxX, screen.maxX) > max(other.minX, screen.minX) {
                if touch(other.maxY, screen.minY) {
                    open.insert(.bottom)
                }
                if touch(other.minY, screen.maxY) {
                    open.insert(.top)
                }
            }
        }
        return open
    }

    /// A scaled screen's size may not be in whole points.
    private static func touch(_ a: CGFloat, _ b: CGFloat) -> Bool {
        abs(a - b) < 1
    }

    /// Which of `screens` the pointer is on. At the top row of a screen it is at `maxY`, which is the `minY` of
    /// the screen above.
    public static func screen(at pointer: CGPoint, among screens: [CGRect]) -> Int? {
        screens.firstIndex { screen in
            pointer.x >= screen.minX && pointer.x < screen.maxX && pointer.y > screen.minY && pointer.y <= screen.maxY
        }
    }
}
