import DesignSystem
import SwiftUI

extension PopoverModel.TileKind {
    /// Stands in for the setting's label.
    var icon: String {
        switch self {
        case .mode: "person.2"
        case .language: "globe"
        case .folder: "folder"
        }
    }
}

/// The arrow at the end of the people's line, as it is drawn: down while the settings are hidden, up while
/// they show. Drawn here and not a symbol, which has room at its sides, so it can end where the settings do.
struct FoldArrow: View {
    static let size = CGSize(width: 10, height: 5.5)

    let isOpen: Bool

    var body: some View {
        DownwardAngle()
            .stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            .frame(width: Self.size.width, height: Self.size.height)
            .rotationEffect(.degrees(isOpen ? 180 : 0))
    }
}

/// An open angle that points down, its line inside the frame.
private struct DownwardAngle: Shape {
    func path(in rect: CGRect) -> Path {
        let inside = rect.insetBy(dx: 0.65, dy: 0.65)
        return Path { path in
            path.move(to: CGPoint(x: inside.minX, y: inside.minY))
            path.addLine(to: CGPoint(x: inside.midX, y: inside.maxY))
            path.addLine(to: CGPoint(x: inside.maxX, y: inside.minY))
        }
    }
}

/// What is drawn of a setting on a card: a small icon over the value, on a soft fill. The first run's
/// picture of the popover draws the same.
struct SettingFace: View {
    let icon: String
    let value: String
    /// Changed for this recording only: a small dot after the icon.
    var changed = false
    var fill = Palette.fill

    /// Measured on what is drawn: about 10 pt over the icon and under the value. A line of text has room
    /// under its letters, so its box ends nearer to the edge than the icon's.
    var body: some View {
        VStack(spacing: 1.5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(height: 12)
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(Palette.text)
                        .frame(width: 4, height: 4)
                        .offset(x: 7)
                        .opacity(changed ? 1 : 0)
                        .animation(Motion.hover, value: changed)
                }
            SlidingText(value, alignment: .center)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.text)
                .frame(height: 16)
        }
        .padding(.horizontal, 5)
        .padding(.top, 9.75)
        .frame(maxWidth: .infinity)
        .frame(height: 48, alignment: .top)
        .background(fill, in: RoundedRectangle(cornerRadius: 8))
    }
}
