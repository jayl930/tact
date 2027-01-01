import CoreGraphics

/// Where the live text's panel was put, how large it is and whether it is folded into its tab. Kept for the
/// next recording, as parts of the screen, so that it fits whatever screen that is.
public struct DrawerPlace: Equatable, Sendable {
    public enum Side: String, Sendable {
        case left, right
    }

    /// How far down the screen it is: 0 is as high as it goes, 1 as low.
    public enum Height: Equatable, Sendable {
        /// The panel, in the room that it leaves free.
        case panel(Double)
        /// The middle of the tab, when that was dragged. The panel opens around it.
        case tab(Double)
    }

    /// 0 is at the left margin, 1 at the right one.
    public let across: Double
    public let height: Height
    public let size: CGSize
    public var isFolded: Bool

    /// Until it is put somewhere: at the right margin, a little above the middle.
    public static let usual = DrawerPlace(across: 1, height: .panel(0.45))

    public init(across: Double, height: Height, size: CGSize = DrawerGeometry.usual, isFolded: Bool = false) {
        self.across = across.clamped(0, 1)
        self.height = switch height {
        case let .panel(part): .panel(part.clamped(0, 1))
        case let .tab(part): .tab(part.clamped(0, 1))
        }
        self.size = CGSize(
            width: size.width.clamped(DrawerGeometry.least.width, DrawerGeometry.most.width),
            height: size.height.clamped(DrawerGeometry.least.height, DrawerGeometry.most.height)
        )
        self.isFolded = isFolded
    }

    /// As `stored` wrote it, now or before the panel could be moved; the usual place for anything else.
    public init(stored: String?) {
        let parts = (stored ?? "").split(separator: " ").map(String.init)
        self = Self.read(parts) ?? Self.readHandle(parts) ?? .usual
    }

    public var stored: String {
        let down = switch height {
        case let .panel(part): "panel \(part)"
        case let .tab(part): "tab \(part)"
        }
        return "\(across) \(down) \(size.width) \(size.height) \(isFolded ? "folded" : "open")"
    }

    private static func read(_ parts: [String]) -> DrawerPlace? {
        guard parts.count == 6, ["open", "folded"].contains(parts[5]),
              let across = number(parts[0]), let down = number(parts[2]),
              let width = number(parts[3]), let height = number(parts[4]) else {
            return nil
        }
        let place: Height
        switch parts[1] {
        case "panel": place = .panel(down)
        case "tab": place = .tab(down)
        default: return nil
        }
        return DrawerPlace(across: across, height: place, size: CGSize(width: width, height: height), isFolded: parts[5] == "folded")
    }

    /// Up to 1.1.21 there was a handle at the screen's edge: its side, and how far down it was.
    private static func readHandle(_ parts: [String]) -> DrawerPlace? {
        guard parts.count == 2, let side = Side(rawValue: parts[0]), let down = number(parts[1]) else {
            return nil
        }
        return DrawerPlace(across: side == .left ? 0 : 1, height: .tab(down))
    }

    private static func number(_ text: String) -> Double? {
        guard let number = Double(text), number.isFinite else {
            return nil
        }
        return number
    }
}

extension Comparable {
    /// Within `low` and `high`; `low` when there is no room between them.
    func clamped(_ low: Self, _ high: Self) -> Self {
        max(low, min(self, high))
    }
}
