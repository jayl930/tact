import CoreGraphics

/// Where the live text's handle was put: the side of the screen, and how far down it. Kept for the next
/// recording, on whatever screen that is.
public struct DrawerPlace: Equatable, Sendable {
    public enum Side: String, Sendable {
        case left, right
    }

    public var side: Side
    /// 0 is as high as the handle goes, 1 as low.
    public var height: Double

    /// Until it is dragged somewhere: the right side, a little above the middle.
    public static let usual = DrawerPlace(side: .right, height: 0.46)

    public init(side: Side, height: Double) {
        self.side = side
        self.height = min(max(height, 0), 1)
    }

    /// As `stored` wrote it; the usual place for anything else.
    public init(stored: String?) {
        let parts = (stored ?? "").split(separator: " ")
        guard parts.count == 2, let side = Side(rawValue: String(parts[0])), let height = Double(parts[1]), height.isFinite else {
            self = .usual
            return
        }
        self.init(side: side, height: height)
    }

    public var stored: String { "\(side.rawValue) \(height)" }
}

/// Where the live text's handle and panel are on a screen, in the screen's own coordinates (from the
/// bottom up). They are one piece: the panel lies past the screen's edge with the handle in front of it,
/// and slides out with the handle on its inner side.
public struct DrawerGeometry: Equatable, Sendable {
    /// The box around the handle that takes the pointer; the handle itself is much thinner.
    public static let handle = CGSize(width: 22, height: 76)
    public static let panel = CGSize(width: 300, height: 232)
    /// Room for the panel's shadow.
    public static let shadow: CGFloat = 32
    /// Between the panel and the screen's edge.
    static let inset: CGFloat = 8
    /// How far the handle's box reaches over the edge.
    static let overlap: CGFloat = 3
    /// The least room above and below the panel.
    static let above: CGFloat = 14
    static let below: CGFloat = 12
    /// From the menu bar to the middle of the handle, at its highest.
    static let highest: CGFloat = 54

    public var screen: CGRect
    /// The height of the menu bar, there or hidden.
    public var menuBar: CGFloat
    public var place: DrawerPlace

    public init(screen: CGRect, menuBar: CGFloat, place: DrawerPlace) {
        self.screen = screen
        self.menuBar = menuBar
        self.place = place
    }

    /// How far below the screen's top the middle of the handle can be.
    private var range: ClosedRange<CGFloat> {
        let top = menuBar + Self.highest
        return top...max(top, screen.height - Self.below - Self.handle.height / 2)
    }

    /// The middle of the handle, from the bottom up. On a whole point, as the window around it is.
    private var middle: CGFloat {
        (screen.maxY - range.lowerBound - (range.upperBound - range.lowerBound) * CGFloat(place.height)).rounded()
    }

    /// The handle at the screen's edge. A little of its box is past the edge.
    public var closedHandle: CGRect {
        let x = place.side == .right ? screen.maxX - Self.handle.width + Self.overlap : screen.minX - Self.overlap
        return CGRect(x: x, y: middle - Self.handle.height / 2, width: Self.handle.width, height: Self.handle.height)
    }

    /// The handle with the panel out, on the panel's inner side.
    public var openHandle: CGRect { closedHandle.offsetBy(dx: -slide, dy: 0) }

    /// The panel out, around the height of the handle and inside the screen.
    public var openPanel: CGRect {
        let x = place.side == .right ? screen.maxX - Self.inset - Self.panel.width : screen.minX + Self.inset
        let lowest = screen.minY + Self.below
        let highest = max(lowest, screen.maxY - menuBar - Self.above - Self.panel.height)
        let y = min(max(middle - Self.panel.height / 2, lowest), highest)
        return CGRect(origin: CGPoint(x: x, y: y), size: Self.panel)
    }

    /// How far the drawer goes back towards the edge to close: to the right this is more than 0.
    public var slide: CGFloat {
        let distance = Self.panel.width + Self.inset + Self.overlap
        return place.side == .right ? distance : -distance
    }

    /// The same from its closed place until nothing of the handle is on the screen.
    public var leave: CGFloat {
        let distance = Self.handle.width - Self.overlap + 10
        return place.side == .right ? distance : -distance
    }

    /// All the drawer is drawn in, open or closed, with its shadow. A part may be past the screen's edge.
    public var canvas: CGRect {
        openPanel.insetBy(dx: -Self.shadow, dy: -Self.shadow).union(closedHandle).union(openHandle)
    }

    /// The window around the drawer: only what shows of it.
    public func window(isOpen: Bool) -> CGRect {
        (isOpen ? canvas : closedHandle).intersection(screen)
    }

    /// A frame on the screen as it is in the canvas, from its top left down.
    public func inCanvas(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - canvas.minX, y: canvas.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    // MARK: Dragging

    /// The handle under a pointer that drags it: its middle follows the pointer sideways, and it stays as
    /// high up as it can be put. `y` is where its middle would be.
    public func draggedHandle(x: CGFloat, y: CGFloat) -> CGRect {
        let half = Self.handle.width / 2
        let x = min(max(x, screen.minX + half), max(screen.minX + half, screen.maxX - half))
        let y = min(max(y, screen.maxY - range.upperBound), screen.maxY - range.lowerBound)
        return CGRect(x: x - half, y: y - Self.handle.height / 2, width: Self.handle.width, height: Self.handle.height)
    }

    /// Where a handle that is let go of belongs: the side it is nearer to, at that height.
    public func place(droppedAt handle: CGRect) -> DrawerPlace {
        let span = range.upperBound - range.lowerBound
        let height = span > 0 ? (screen.maxY - handle.midY - range.lowerBound) / span : 0
        return DrawerPlace(side: handle.midX < screen.midX ? .left : .right, height: Double(height))
    }
}
