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
