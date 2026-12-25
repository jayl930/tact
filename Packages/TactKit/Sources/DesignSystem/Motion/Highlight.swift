import SwiftUI

/// Where a list's highlight is: the picked row, one turn of the run loop later. A pick first swaps the
/// detail, which can take a few frames to lay out; a slide started in that same update lost those
/// frames and jumped. Started after it, the slide has every frame. It slides to any row in sight: a list
/// that slid only to rows nearby read as sliding some of the time.
public struct Highlight<ID: Hashable & Sendable, Content: View>: View {
    let picked: ID?
    @ViewBuilder let content: (ID?) -> Content
    @State private var lit: ID?

    public init(_ picked: ID?, @ViewBuilder content: @escaping (ID?) -> Content) {
        self.picked = picked
        self.content = content
        _lit = State(initialValue: picked)
    }

    public var body: some View {
        content(lit)
            .onChange(of: picked) { _, new in
                Task {
                    withAnimation(Motion.selection) { lit = new }
                }
            }
    }
}

/// A row's background in such a list: the picked row's, which slides from row to row, or the pointer's.
///
/// A row under the pointer looks as filled as the picked one, and stays so while the highlight comes to it
/// or leaves it. The pointer's shade used to fade while the highlight was still on its way: the row went
/// empty for a moment and was filled again. While the highlight moves, such a row is filled in its color:
/// that covers it, where the pointer's see-through shade on top of it would be darker than either.
public struct RowBackground: View {
    let selected: Bool
    let hovering: Bool
    let color: Color
    let radius: CGFloat
    /// The highlight has come to rest since the row was picked (true) or another one was (false). Nil
    /// while it moves.
    @State private var rested: Bool?
    /// The pointer was on the row when it was picked.
    @State private var held = false
    /// When the pointer last left the row.
    @State private var left = Date.distantPast

    public init(selected: Bool, hovering: Bool, color: Color, radius: CGFloat) {
        self.selected = selected
        self.hovering = hovering
        self.color = color
        self.radius = radius
        _rested = State(initialValue: selected)
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(fill)
            // The pointer's shade turns into the highlight's color, and hides the press behind it, before
            // the highlight can come from the next row: half see-through on top of it, it was darker. When
            // another row is picked, nothing here is left to fade.
            .transaction(value: selected) { $0.animation = selected ? Motion.press(true) : nil }
            .background {
                if selected {
                    SelectionBackground(color, radius: radius)
                        .transition(.identity)
                }
            }
            .onChange(of: hovering) { _, now in
                if !now {
                    left = Date()
                }
            }
            .onChange(of: selected) { _, now in
                held = now && pointed
                rested = nil
            }
            .task(id: selected) {
                // Nothing moves for a row that has just been made.
                guard rested != selected else {
                    return
                }
                try? await Task.sleep(for: .seconds(Motion.selectionSettles))
                if !Task.isCancelled {
                    withAnimation(Motion.unhover) { rested = selected }
                }
            }
    }

    private var fill: Color {
        // The states follow a pick one update later. Until then the values themselves say it.
        let moving = rested != selected
        if selected {
            return moving && (held || pointed) ? color : .clear
        }
        guard hovering else {
            return .clear
        }
        return moving ? color : Palette.rowHover
    }

    /// The pointer is on the row, or has just left it. A click shows only once the page has changed, and a
    /// quick hand is somewhere else by then.
    private var pointed: Bool { hovering || Date().timeIntervalSince(left) < 0.3 }
}
