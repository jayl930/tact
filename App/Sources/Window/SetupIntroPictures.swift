import DesignSystem
import SwiftUI
import TactCore

// What the pictures on the first run's cards are made of: small, still copies of the app, in its language
// and colors. The people and meetings in them are made up.

/// The ground a picture stands on. It fills the room it gets, and the picture is drawn for that size.
struct IntroStage<Content: View>: View {
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { room in
            ZStack(alignment: .topLeading) { content(room.size) }
                .frame(width: room.size.width, height: room.size.height, alignment: .topLeading)
        }
        .background(Palette.sidebar)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.hairline))
        // A picture of the app, not the app.
        .allowsHitTesting(false)
    }
}

/// A picture drawn at its own size and scaled into the middle of a stage.
struct IntroFitted<Content: View>: View {
    /// What it is drawn at.
    let size: CGSize
    let room: CGSize
    /// The largest it gets.
    var most: CGFloat = 1
    @ViewBuilder let content: () -> Content

    private var scale: CGFloat {
        let wide = (room.width - 48) / size.width
        let tall = (room.height - 24) / size.height
        return max(0.4, min(most, wide, tall))
    }

    var body: some View {
        content()
            .frame(width: size.width, height: size.height)
            .scaleEffect(scale)
            .frame(width: room.width, height: room.height)
    }
}

// MARK: Labels

/// The room at both sides of a picture in the middle of a stage, for what its parts are called.
struct IntroSides {
    let stage: CGFloat
    let picture: CGFloat

    /// The picture's edges.
    var left: CGFloat { ((stage - picture) / 2).rounded() }
    var right: CGFloat { left + picture.rounded() }
    /// How long a line is. With little room it is shorter, and the words wrap.
    var lead: CGFloat { left >= 200 ? 28 : 14 }
    /// Where the lines at the left and at the right end, 6 pt and their length from the picture.
    var leftEnd: CGFloat { left - 6 - lead }
    var rightEnd: CGFloat { right + 6 + lead }
    /// How wide the words are, 8 pt after their line and at least 6 pt from the stage's edge.
    var words: CGFloat { max(0, min(210, left - lead - 20)) }
}

/// What a part of a picture is, at the end of its line. `y` is the line's.
struct IntroLabel: View {
    let sides: IntroSides
    var atLeft = false
    let y: CGFloat
    let title: String
    let note: String

    var body: some View {
        VStack(alignment: atLeft ? .trailing : .leading, spacing: 2) {
            Text(title)
                .textRole(.section)
                // One line, so the labels keep their distance; a long one is a little smaller in a small window.
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(note)
                .textRole(.secondary)
                .lineSpacing(1)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(atLeft ? .trailing : .leading)
        .frame(width: sides.words, alignment: atLeft ? .trailing : .leading)
        // The line meets the middle of the title.
        .offset(x: atLeft ? sides.leftEnd - 8 - sides.words : sides.rightEnd + 8, y: y - 8)
        .accessibilityElement(children: .combine)
    }
}

/// Thin lines from parts of a picture to their labels. All in one path: they are see-through, and where
/// two met they would be darker.
struct IntroLines: View {
    let path: Path

    var body: some View {
        path
            // The points are whole, and a line between two of them would blur over both.
            .offsetBy(dx: 0.5, dy: 0.5)
            .stroke(Palette.outline, lineWidth: 1)
            .accessibilityHidden(true)
    }
}

// MARK: People

/// Someone in the pictures.
struct Someone {
    let name: String
    let color: Int
    private let id = UUID()

    init(name: String, color: Int) {
        self.name = name
        self.color = color
    }

    var avatar: AvatarStack.Item { .init(id: id, initial: String(name.prefix(1)), colorIndex: color) }

    @MainActor static var team: [Someone] {
        [
            Someone(name: tr("Nina", "지수"), color: 0),
            Someone(name: tr("Alex", "민준"), color: 1),
            Someone(name: tr("Daniel", "도윤"), color: 2),
            Someone(name: tr("Sora", "서연"), color: 3),
        ]
    }

    @MainActor static var me: Someone { Someone(name: tr("Me", "나"), color: 7) }
    @MainActor static var colleague: Someone { Someone(name: tr("Priya", "하윤"), color: 4) }

    /// The meeting they are all in.
    @MainActor static var weekly: String { tr("Weekly sync", "주간 회의") }
}

/// Someone's avatar, without the ring that sets it off from a neighbour.
struct IntroFace: View {
    let person: Someone
    let size: CGFloat

    var body: some View {
        Avatar(initial: person.avatar.initial, color: Palette.person(person.color), size: size, ring: .clear)
    }
}

/// People around a laptop, or some of them in a call on it.
struct IntroScene: View {
    let left: [Someone]
    var right: [Someone] = []
    /// Who is in the call. Without one the laptop hears the room.
    var screen: [Someone] = []
    let room: CGSize

    private var laptop: CGSize {
        switch screen.count {
        case 0: CGSize(width: 92, height: 62)
        case 1, 2: CGSize(width: 108, height: 82)
        default: CGSize(width: 136, height: 82)
        }
    }

    var body: some View {
        // As large as the widest of them, so those beside each other have the same scale.
        IntroFitted(size: CGSize(width: 222, height: 88), room: room, most: 1.2) {
            HStack(spacing: 18) {
                people(left)
                Laptop(size: laptop) {
                    if screen.isEmpty {
                        MiniWave(scale: 1.9)
                    } else {
                        ForEach(screen, id: \.color) { IntroFace(person: $0, size: 30) }
                    }
                }
                if !right.isEmpty {
                    people(right)
                }
            }
        }
    }

    private func people(_ people: [Someone]) -> some View {
        VStack(spacing: 8) {
            ForEach(people, id: \.color) { IntroFace(person: $0, size: 34) }
        }
    }
}

private struct Laptop<Content: View>: View {
    let size: CGSize
    @ViewBuilder let screen: () -> Content

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 9)
        VStack(spacing: 0) {
            HStack(spacing: 7) { screen() }
                .frame(width: size.width, height: size.height)
                .background(Palette.tile, in: shape)
                .overlay(shape.strokeBorder(Palette.outline, lineWidth: 1.5))
            UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5)
                .fill(Palette.outline)
                .frame(width: size.width + 26, height: 5)
        }
    }
}

// MARK: The Mac

/// The menu bar at the top of a stage.
struct IntroMenuBar: View {
    let time: String
    /// Tact's icon is what the picture is about.
    var shows = false

    static let height: CGFloat = 28
    /// The middle of Tact's icon, from the right, when the picture is about it: the margin, the time, the
    /// search icon and half the icon's own box, with the gaps between them.
    static let icon: CGFloat = 16 + 38 + 14 + 14 + 14 + 15

    var body: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            Image("MenuBarIcon")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 15, height: 15)
                .frame(width: 30, height: 22)
                .background(shows ? Palette.control : .clear, in: RoundedRectangle(cornerRadius: 5))
            if shows {
                Image(systemName: "magnifyingglass")
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 14)
            }
            Text(verbatim: time)
                .font(.system(size: 12, weight: .medium))
                .fixedSize()
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.height)
        .background(Palette.tile)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Another app's window, with nothing of it but the three buttons.
struct IntroWindow<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: () -> Content

    /// The buttons' row.
    static var bar: CGFloat { 32 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Palette.off).frame(width: 10, height: 10)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Self.bar)
            content()
        }
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
        .raised(Palette.background, radius: 12)
    }
}

/// A line of text too small to read.
struct IntroGrayLine: View {
    let width: CGFloat
    var height: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: height / 2)
            .fill(Palette.off)
            .opacity(0.55)
            .frame(width: max(0, width), height: height)
    }
}

/// A window or panel in a picture: an edge and a soft shadow.
private struct Raised: ViewModifier {
    let color: Color
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content
            .background(color, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.popoverEdge))
            .background(shape.fill(color).shadow(color: .black.opacity(0.2), radius: 9, y: 4))
    }
}

extension View {
    func raised(_ color: Color, radius: CGFloat) -> some View {
        modifier(Raised(color: color, radius: radius))
    }

    /// Drawn at `size`, scaled, and as large as that for what is around it.
    func scaled(_ scale: CGFloat, from size: CGSize) -> some View {
        frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
    }
}
