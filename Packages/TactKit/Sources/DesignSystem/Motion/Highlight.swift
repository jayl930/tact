import SwiftUI

/// Where a list's highlight is: the picked row, one turn of the run loop later. A pick first swaps the
/// detail, which can take a few frames to lay out; a slide started in that same update lost those
/// frames and jumped. Started after it, the slide has every frame. It slides to any row: a list that
/// slid only to rows nearby read as sliding some of the time.
public struct Highlight<ID: Hashable & Sendable, Content: View>: View {
    let picked: ID?
    @ViewBuilder let content: (ID?) -> Content
    @State private var lit: ID?
    /// False until the first pick: the highlight is on `picked` itself.
    @State private var following = false

    public init(_ picked: ID?, @ViewBuilder content: @escaping (ID?) -> Content) {
        self.picked = picked
        self.content = content
    }

    public var body: some View {
        content(following ? lit : picked)
            .onChange(of: picked) { old, new in
                if !following {
                    lit = old
                    following = true
                }
                Task {
                    withAnimation(Motion.selection) { lit = new }
                }
            }
    }
}

/// A row's background in such a list: the picked row's, which slides from row to row, or the pointer's.
///
/// A row picked with the pointer on it is filled already, in nearly the highlight's own color. It stays
/// filled until the highlight has come: the pointer's shade used to fade while the highlight was still on
/// its way, and the row went empty for a moment and was filled again.
public struct RowBackground: View {
    let selected: Bool
    let hovering: Bool
    let color: Color
    let radius: CGFloat
    /// The row was under the pointer when it was picked, and the highlight is still on its way.
    @State private var held = false

    public init(selected: Bool, hovering: Bool, color: Color, radius: CGFloat) {
        self.selected = selected
        self.hovering = hovering
        self.color = color
        self.radius = radius
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(fill)
            // The pointer's shade turns into the highlight's color, and back, in the frame of the pick.
            .transaction(value: selected) { $0.animation = nil }
            .background {
                if selected {
                    SelectionBackground(color, radius: radius)
                        .transition(.identity)
                }
            }
            .onChange(of: selected) { _, now in held = now && hovering }
            // Then the highlight lies under it, as large and in the same color, so letting go shows nothing.
            .task(id: held) {
                guard held else {
                    return
                }
                try? await Task.sleep(for: .seconds(Motion.selectionSettles))
                if !Task.isCancelled {
                    held = false
                }
            }
    }

    private var fill: Color {
        guard selected else {
            return hovering ? Palette.rowHover : .clear
        }
        // `held` follows the pick one update later: until then the pointer itself says it.
        return held || hovering ? color : .clear
    }
}
