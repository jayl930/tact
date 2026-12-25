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
/// A row picked with the pointer on it is filled already, and stays filled until the highlight has come.
/// The pointer's shade, which looks the same, used to fade while the highlight was still on its way: the
/// row went empty for a moment and was filled again.
public struct RowBackground: View {
    let selected: Bool
    let hovering: Bool
    let color: Color
    let radius: CGFloat
    /// The row was under the pointer when it was picked. It counts until the highlight has come.
    @State private var held = false
    /// The highlight has come, and lies under the row.
    @State private var arrived = false

    public init(selected: Bool, hovering: Bool, color: Color, radius: CGFloat) {
        self.selected = selected
        self.hovering = hovering
        self.color = color
        self.radius = radius
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(fill)
            // The pointer's shade deepens into the highlight's color as the press lets go. A row that is
            // no longer picked is empty in that same frame: the highlight leaves from there.
            .transaction(value: selected) { $0.animation = selected ? Motion.press(false) : nil }
            .background {
                if selected {
                    SelectionBackground(color, radius: radius)
                        .transition(.identity)
                }
            }
            .onChange(of: selected) { _, now in
                held = now && hovering
                arrived = false
            }
            .task(id: selected) {
                guard selected else {
                    return
                }
                try? await Task.sleep(for: .seconds(Motion.selectionSettles))
                // The highlight is as large and has the same color, so letting go of the fill shows nothing.
                if !Task.isCancelled {
                    arrived = true
                }
            }
    }

    private var fill: Color {
        guard selected else {
            return hovering ? Palette.rowHover : .clear
        }
        // `held` follows the pick one update later: until then the pointer itself says it.
        return !arrived && (held || hovering) ? color : .clear
    }
}
