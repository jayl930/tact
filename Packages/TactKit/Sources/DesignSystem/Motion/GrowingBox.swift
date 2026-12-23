import SwiftUI

/// The box of a button that grows into what it started: Record into the recorder, Transcribe into its
/// progress. Small, it is an outlined pill that darkens under the pointer; grown, a filled card. What
/// is inside belongs to the caller: the button, and what shows once the box has grown.
///
/// It moves in whatever animation its state changes in: the popover's fold for Record, the page's fade
/// for Transcribe. With Reduce Motion it does not grow: it has its new size at once, and what is inside
/// changes with it, in that frame. What should still fade in there arrives by `Motion.reveal`, which
/// then plays on its own.
public struct GrowingBox<Content: View>: View {
    let grown: Bool
    let hovering: Bool
    let backing: Color?
    let content: Content
    @Environment(\.reducesMotion) private var reduced

    /// `backing` is drawn under the box where something can slide beneath it: the small box's own fill
    /// is see-through.
    public init(grown: Bool, hovering: Bool, backing: Color? = nil, @ViewBuilder content: () -> Content) {
        self.grown = grown
        self.hovering = hovering
        self.backing = backing
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: grown ? 12 : 20, style: .circular)
        ZStack {
            if let backing {
                shape.fill(backing)
            }
            shape
                .fill(grown ? Palette.tile : Palette.faint)
                .overlay {
                    shape.strokeBorder(grown ? Color.clear : (hovering ? Palette.outlineHover : Palette.outline), lineWidth: 1.5)
                }
            content
        }
        .frame(height: grown ? 60 : 40)
        .transaction(value: grown) { transaction in
            if reduced {
                transaction.animation = nil
            }
        }
    }
}
