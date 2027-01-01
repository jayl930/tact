import SwiftUI

/// Three lines of text, the last one shorter: the sign of live text. Drawn for a box of 16 pt, and larger or
/// smaller with its own.
public struct LinesShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = rect.width / 16
        return Path { path in
            for (y, end) in [(4, 13.5), (8, 13.5), (12, 9)] as [(CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: rect.minX + 2.5 * scale, y: rect.minY + y * scale))
                path.addLine(to: CGPoint(x: rect.minX + end * scale, y: rect.minY + y * scale))
            }
        }
    }
}
