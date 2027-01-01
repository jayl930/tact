import SwiftUI

/// How a `Drawer` is drawn.
public struct DrawerState: Equatable, Sendable {
    public enum Part: Sendable {
        case panel
        /// What the panel is folded into. What is in the panel doesn't exist then, and costs nothing.
        case tab
    }

    public var part: Part
    /// The side of the screen it is nearer to, and leaves by.
    public var side: DrawerPlace.Side
    /// In its place, not past the edge.
    public var isOut = true
    public var isShown = true
    /// How far it is from its place until it is past the edge: to the right this is more than 0. The canvas
    /// has room for it. 0 while it isn't about to come or go.
    public var way: CGFloat = 0
    /// The pointer is on the panel, or drags it: the bar beside it and the mark in its corner show.
    public var isHeld = false
    /// The pointer is on the bar.
    public var isOnBar = false
    /// Pushed so far past the edge that it folds when it is let go of.
    public var isPushedOut = false

    public init(part: Part = .tab, side: DrawerPlace.Side = .right) {
        self.part = part
        self.side = side
    }

    /// Room for the shadow, and for the bar beside the panel.
    var margin: CGFloat {
        switch part {
        case .panel: 32
        case .tab: 18
        }
    }

    /// All that a panel or a tab at `frame` on the screen is drawn in, with its shadow and its way.
    public func canvas(around frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - margin + min(way, 0), y: frame.minY - margin,
               width: frame.width + margin * 2 + abs(way), height: frame.height + margin * 2)
    }
}

/// The panel that floats on the screen with a bar beside it, or the tab at the screen's edge it is folded
/// into. It fills its canvas (`DrawerState.canvas`), so whoever sizes that sizes the panel.
///
/// It comes and goes by `Motion.drawer`, past the edge. It fades by `drawerIn` and `drawerOut`. With Reduce
/// Motion nothing slides: it only fades, in and out by `drawerIn`.
public struct Drawer<Content: View>: View {
    private let state: DrawerState
    private let content: Content
    @Environment(\.reducesMotion) private var reduced

    public init(_ state: DrawerState, @ViewBuilder content: () -> Content) {
        self.state = state
        self.content = content()
    }

    public var body: some View {
        ZStack {
            switch state.part {
            case .panel: panel.transition(.identity)
            case .tab: DrawerTab(side: state.side).transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(state.margin)
        .padding(state.side == .right ? .trailing : .leading, abs(state.way))
        // The slide moves the panel and what is on it together. Without this each takes its own animation
        // for it.
        .geometryGroup()
        .offset(x: state.isOut ? 0 : state.way)
        .animation(Motion.drawer, value: state.isOut)
        .opacity(state.isShown ? 1 : 0)
        .animation(state.isShown || reduced ? Motion.drawerIn : Motion.drawerOut, value: state.isShown)
    }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let isRight = state.side == .right
        return content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                shape
                    .fill(Palette.background)
                    .shadow(color: .black.opacity(0.14), radius: 1, y: 0.5)
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            }
            .overlay { shape.strokeBorder(Palette.popoverEdge, lineWidth: 1).allowsHitTesting(false) }
            .overlay(alignment: .bottomTrailing) {
                ResizeMark()
                    .stroke(Palette.mark, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    .frame(width: 10, height: 10)
                    .padding(5)
                    .modifier(ShownWhileHeld(isHeld: state.isHeld))
            }
            .overlay(alignment: isRight ? .leading : .trailing) {
                let beside = DrawerGeometry.bar.width - DrawerGeometry.overlap
                DrawerHandle(isBig: state.isOnBar)
                    .frame(width: DrawerGeometry.bar.width, height: DrawerGeometry.bar.height)
                    .offset(x: isRight ? -beside : beside)
                    .modifier(ShownWhileHeld(isHeld: state.isHeld))
            }
            // Fades as one picture: its own shadow showed through the panel.
            .compositingGroup()
            .opacity(state.isPushedOut ? 0.55 : 1)
            .animation(Motion.swap, value: state.isPushedOut)
    }
}

/// What only shows while the pointer is on the panel.
private struct ShownWhileHeld: ViewModifier {
    let isHeld: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isHeld ? 1 : 0)
            .animation(Motion.hovering(isHeld), value: isHeld)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Two short lines across the corner, in a box of 10 pt.
private struct ResizeMark: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + 9, y: rect.minY + 2))
            path.addLine(to: CGPoint(x: rect.minX + 2, y: rect.minY + 9))
            path.move(to: CGPoint(x: rect.minX + 9, y: rect.minY + 6))
            path.addLine(to: CGPoint(x: rect.minX + 6, y: rect.minY + 9))
        }
    }
}

/// What the panel is folded into: a small tab that hangs from the screen's edge, round on its inner side.
private struct DrawerTab: View {
    let side: DrawerPlace.Side

    var body: some View {
        let left: CGFloat = side == .right ? 10 : 0
        let right: CGFloat = side == .right ? 0 : 10
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: left, bottomLeadingRadius: left, bottomTrailingRadius: right, topTrailingRadius: right, style: .continuous
        )
        LinesShape()
            .stroke(Palette.text, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            .frame(width: 11, height: 11)
            .frame(width: DrawerGeometry.tab.width, height: DrawerGeometry.tab.height)
            .background {
                shape
                    .fill(Palette.tab)
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
            }
            .overlay { shape.strokeBorder(Palette.tabEdge, lineWidth: 0.5) }
            .accessibilityHidden(true)
    }
}

/// The bar beside the panel: a thin grey pill with a soft light rim, so it can be seen on anything. It grows
/// under the pointer.
public struct DrawerHandle: View {
    private let isBig: Bool

    public init(isBig: Bool) {
        self.isBig = isBig
    }

    public var body: some View {
        let size = isBig ? CGSize(width: 7, height: 56) : CGSize(width: 5, height: 46)
        RoundedRectangle(cornerRadius: 5)
            .fill(Color(.sRGB, red: 128 / 255, green: 128 / 255, blue: 136 / 255))
            .opacity(isBig ? 0.95 : 0.7)
            .background {
                // Around the pill, not under it: its grey is see-through.
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.white.opacity(0.55), lineWidth: 1)
                    .padding(-0.5)
            }
            .animation(Motion.swap, value: isBig)
            .frame(width: size.width, height: size.height)
            .animation(Motion.grip, value: isBig)
    }
}
