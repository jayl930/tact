import CoreGraphics

/// The edges of the live text's panel that a drag moves: one, or the two of a corner.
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

    public init(screen: CGRect, menuBar: CGFloat) {
        self.screen = screen
        self.menuBar = menuBar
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

    /// A panel dragged from `start`. It goes to its margin near an edge, and only sideways past the screen.
    public func moved(_ start: CGRect, x: CGFloat, y: CGFloat) -> CGRect {
        let x = (start.minX + x).rounded().clamped(screen.minX - start.width + Self.remains, screen.maxX - Self.remains)
        let y = (start.minY + y).rounded().clamped(area.minY, area.maxY - start.height)
        return CGRect(
            x: snapped(x, area.minX, area.maxX - start.width),
            y: snapped(y, area.minY, area.maxY - start.height),
            width: start.width, height: start.height
        )
    }

    /// `snap` from the margin on the inside, and as far from the screen's edge on the outside.
    private func snapped(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        let outside = Self.snap + Self.inset
        if value > low - outside, value < low + Self.snap {
            return low
        }
        return value > high - Self.snap && value < high + outside ? high : value
    }

    /// Far enough past a side of the screen to fold when it is let go of.
    public func isPushedOut(_ panel: CGRect) -> Bool {
        panel.minX < screen.minX - Self.pushed || panel.maxX > screen.maxX + Self.pushed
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

    /// A tab dragged from `start`, anywhere on the screen.
    public func movedTab(_ start: CGRect, x: CGFloat, y: CGFloat) -> CGRect {
        let half = start.height / 2
        return CGRect(
            x: (start.minX + x).rounded().clamped(screen.minX, screen.maxX - start.width),
            y: (start.minY + y).rounded().clamped(tabRange.low - half, tabRange.high - half),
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
