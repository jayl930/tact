import SwiftUI

/// Round initial avatar, optionally overlapping a neighbour with a ring in the background color.
public struct Avatar: View {
    let initial: String
    let color: Color
    let size: CGFloat
    let ring: Color

    public init(initial: String, color: Color, size: CGFloat = 20, ring: Color = Palette.background) {
        self.initial = initial
        self.color = color
        self.size = size
        self.ring = ring
    }

    public var body: some View {
        Text(initial)
            .font(.system(size: size * (size < 24 ? 0.45 : 0.39), weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: Circle())
            .overlay(Circle().stroke(ring, lineWidth: 2))
            .accessibilityHidden(true)
    }
}

/// A group's mark, where a person has an avatar: two people in a circle, as in the popover's grid.
public struct GroupIcon: View {
    let size: CGFloat

    public init(size: CGFloat = 20) {
        self.size = size
    }

    public var body: some View {
        Image(systemName: "person.2")
            .font(.system(size: size * 0.38))
            .foregroundStyle(Palette.text)
            .frame(width: size, height: size)
            .background(Palette.control, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A row of overlapping avatars.
public struct AvatarStack: View {
    public struct Item: Identifiable, Hashable {
        public var id: UUID
        public var initial: String
        public var colorIndex: Int

        public init(id: UUID, initial: String, colorIndex: Int) {
            self.id = id
            self.initial = initial
            self.colorIndex = colorIndex
        }
    }

    let items: [Item]
    let limit: Int
    let size: CGFloat
    let ring: Color

    public init(_ items: [Item], limit: Int = 5, size: CGFloat = 20, ring: Color = Palette.background) {
        self.items = items
        self.limit = limit
        self.size = size
        self.ring = ring
    }

    public var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(items.prefix(limit)) { item in
                Avatar(initial: item.initial, color: Palette.person(item.colorIndex), size: size, ring: ring)
            }
        }
    }
}
