import SwiftUI

/// A short row of choices in one rounded track, with the picked one raised.
public struct Segmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let track: Color
    let thumb: Color
    let height: CGFloat
    let fontSize: CGFloat
    /// Stretches the choices over the width they are given, all the same size.
    let fills: Bool
    let title: (Value) -> String

    public init(
        selection: Binding<Value>,
        options: [Value],
        track: Color = Palette.tile,
        thumb: Color = Palette.background,
        height: CGFloat = 22,
        fontSize: CGFloat = 12,
        fills: Bool = false,
        title: @escaping (Value) -> String
    ) {
        _selection = selection
        self.options = options
        self.track = track
        self.thumb = thumb
        self.height = height
        self.fontSize = fontSize
        self.fills = fills
        self.title = title
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button { selection = option } label: {
                    // The bold title holds the space, so picking another one doesn't move the row.
                    Text(title(option))
                        .fontWeight(.semibold)
                        .hidden()
                        .overlay { Text(title(option)).fontWeight(on ? .semibold : .regular).fixedSize() }
                        .font(.system(size: fontSize))
                        .lineLimit(1)
                        .padding(.horizontal, fills ? 0 : 10)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: height)
                        .foregroundStyle(on ? Palette.text : Palette.secondary)
                        .background(on ? thumb : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(track, in: RoundedRectangle(cornerRadius: 8))
    }
}
