import DesignSystem
import SwiftUI
import TactCore

/// The popover, drawn at the top of a panel that is taller and wider than it (see StatusItemController).
/// Its height changes here, in the same SwiftUI animation as what changes inside it, so the top edge
/// never moves and the bottom edge, the content and the shadow move together.
struct PopoverRoot: View {
    static let width: CGFloat = 300
    /// Room for the shadow beside and below the popover.
    static let margin: CGFloat = 24
    /// Room for the shadow above it.
    static let topMargin: CGFloat = 6

    /// Opening and closing only fade, in place under the icon, like the system's own menus. It used to
    /// drop in from 6 pt up while growing from 96 %, and rise again on close: an up-and-down that
    /// read as the popover moving, not appearing.
    static var opening: Animation { Motion.menuIn }
    /// Seconds the panel takes to fade out.
    static var closing: TimeInterval { Motion.menuOutSeconds }

    @Environment(PopoverModel.self) private var model
    /// Where the popover is in the panel, so a click beside it can close it.
    let onFrame: (CGRect) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        LauncherView()
            .padding(16)
            .frame(width: Self.width)
            .foregroundStyle(Palette.text)
            .background(Palette.background)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Palette.popoverEdge, lineWidth: 1)
            }
            // Behind the popover rather than on it, so only the outline is shadowed, not every
            // label and avatar.
            .background {
                shape
                    .fill(Palette.background)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                    .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
            .opacity(model.isOpen ? 1 : 0)
            .padding(.top, Self.topMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct PeopleAvatars: View {
    @Environment(Library.self) private var library
    let ids: [UUID]
    var limit = 5
    var size: CGFloat = 20
    var ring = Palette.background

    var body: some View {
        AvatarStack(
            ids.compactMap { library.person($0) }.map { .init(id: $0.id, initial: $0.initial, colorIndex: $0.colorIndex) },
            limit: limit,
            size: size,
            ring: ring
        )
    }
}

struct IconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        // Dips like every other icon button when pressed.
        .buttonStyle(.pressableIcon)
        .accessibilityLabel(label)
    }
}
