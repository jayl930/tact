import SwiftUI

/// How far out a `Drawer` is.
public enum DrawerStage: Sendable {
    /// Past the edge, handle and all.
    case away
    /// The handle at the edge.
    case closed
    case open
}

/// How a `Drawer` is drawn.
public struct DrawerState: Equatable, Sendable {
    public var stage = DrawerStage.away
    /// The panel exists. While the drawer rests closed it needn't, and what is in it costs nothing.
    public var hasPanel = false
    public var showsPanel = false
    /// The pointer is on the handle, or drags it.
    public var isHeld = false

    public init(stage: DrawerStage = .away) {
        self.stage = stage
    }
}

/// A handle at the screen's edge and the panel it pulls out, drawn as one piece in the canvas of its
/// `DrawerGeometry`. It slides by `Motion.drawer`; the panel fades by `drawerIn` and `drawerOut`, out of
/// sight before its corner has reached the edge. With Reduce Motion nothing slides: whoever closes it
/// fades the panel first (`DrawerState.showsPanel`) and puts the handle back after that.
public struct Drawer<Content: View>: View {
    private let geometry: DrawerGeometry
    private let state: DrawerState
    private let content: Content
    @Environment(\.reducesMotion) private var reduced

    public init(_ geometry: DrawerGeometry, state: DrawerState, @ViewBuilder content: () -> Content) {
        self.geometry = geometry
        self.state = state
        self.content = content()
    }

    public var body: some View {
        let handle = geometry.inCanvas(geometry.openHandle)
        ZStack(alignment: .topLeading) {
            if state.hasPanel {
                panel
            }
            DrawerHandle(isBig: state.isHeld || state.stage == .open)
                .frame(width: handle.width, height: handle.height)
                .offset(x: handle.minX, y: handle.minY)
                .allowsHitTesting(false)
        }
        .frame(width: geometry.canvas.width, height: geometry.canvas.height, alignment: .topLeading)
        // The slide moves the handle and the panel together. Without this each takes its own animation for
        // it, the panel its fade's and the handle its growing, and the handle slides across the text.
        .geometryGroup()
        .offset(x: shift)
        .animation(Motion.drawer, value: state.stage)
    }

    private var shift: CGFloat {
        switch state.stage {
        case .open: 0
        case .closed: geometry.slide
        case .away: geometry.slide + geometry.leave
        }
    }

    private var panel: some View {
        let frame = geometry.inCanvas(geometry.openPanel)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return content
            .frame(width: frame.width, height: frame.height)
            .background {
                shape
                    .fill(Palette.background)
                    .shadow(color: .black.opacity(0.14), radius: 1, y: 0.5)
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            }
            .overlay { shape.strokeBorder(Palette.popoverEdge, lineWidth: 1).allowsHitTesting(false) }
            .offset(x: frame.minX, y: frame.minY)
            .opacity(state.showsPanel ? 1 : 0)
            .animation(state.showsPanel || reduced ? Motion.drawerIn : Motion.drawerOut, value: state.showsPanel)
    }
}

/// The handle itself: a thin grey pill with a soft light rim, so it can be seen on anything. It grows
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
