import DesignSystem
import SwiftUI
import TactCore

struct PopoverRoot: View {
    /// The content's height, for the panel to follow in step with SwiftUI's animations.
    let onHeight: (CGFloat) -> Void

    var body: some View {
        LauncherView()
            .padding(16)
            .frame(width: 300)
            .foregroundStyle(Palette.text)
            .background(Palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.popoverEdge, lineWidth: 1)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
            // Pinned to the top, so a panel that is still resizing only ever clips the bottom.
            .frame(maxHeight: .infinity, alignment: .top)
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
