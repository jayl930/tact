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
        .padding(.top, 10.25)
        .frame(maxWidth: .infinity)
        .frame(height: 48, alignment: .top)
        .background(fill, in: RoundedRectangle(cornerRadius: 8))
    }
}
