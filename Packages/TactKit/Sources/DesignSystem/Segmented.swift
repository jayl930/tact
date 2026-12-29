import SwiftUI

/// A short row of choices in one rounded track, with the picked one raised.
public struct Segmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let track: Color
    let thumb: Color
    let height: CGFloat
    let fontSize: CGFloat
    /// Room at each side of a title, where the choices are as wide as their titles.
    let inset: CGFloat
    /// Stretches the choices over the width they are given, all the same size.
    let fills: Bool
    let title: (Value) -> String

    public init(
        selection: Binding<Value>,
        options: [Value],
        track: Color = Palette.tile,
        thumb: Color = Palette.background,
        height: CGFloat = 24,
        fontSize: CGFloat = 12,
        inset: CGFloat = 10,
        fills: Bool = false,
        title: @escaping (Value) -> String
    ) {
        _selection = selection
        self.options = options
        self.track = track
        self.thumb = thumb
        self.height = height
        self.fontSize = fontSize
        self.inset = inset
        self.fills = fills
        self.title = title
    }

    @Namespace private var thumbSpace
    @State private var hovered: Value?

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
                        // A narrow row squeezes the text beside it, never a choice: the title would
                        // run over its neighbour.
                        .fixedSize(horizontal: !fills, vertical: false)
                        .padding(.horizontal, fills ? 0 : inset)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: height)
                        // Only the thumb moves. A title that fades between weights loses its Korean letters halfway.
                        .transaction { $0.animation = nil }
                        // Outside that, so its colour can ease under the pointer while the title itself gets
                        // no animation. The picked one has its colour at once, with its weight.
                        .hoverTint(hovered == option, rest: on ? Palette.text : Palette.secondary, over: Palette.text)
                        .background {
                            // One thumb that slides to the choice instead of jumping.
                            if on {
                                SelectionBackground(thumb, radius: 6, id: "thumb")
                                    .transition(.identity)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(SegmentPress())
                .onHover { hovered = $0 ? option : (hovered == option ? nil : hovered) }
                .accessibilityAddTraits(on ? .isSelected : [])
                // The thumb slides under the titles it passes.
                .zIndex(on ? -1 : 0)
            }
        }
        // Inside the track, so the thumb is drawn on it.
        .selectionHost(thumbSpace)
        .padding(2)
        .background(track, in: RoundedRectangle(cornerRadius: 8))
        // Titles don't animate by themselves, so without this they jump ahead of a control that moves.
        .geometryGroup()
        .animation(Motion.segment, value: selection)
    }
}

/// A choice dims a little while it is pressed.
private struct SegmentPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
    }
}
