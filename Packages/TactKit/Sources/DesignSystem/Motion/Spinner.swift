import SwiftUI

/// The small spinner for work that may be quick: it holds its place at once but shows only once the
/// work has taken `Motion.spinnerDelay`, so a check that answers at once doesn't flash it.
public struct Spinner: View {
    @State private var shown = false

    public init() {}

    public var body: some View {
        ProgressView()
            .controlSize(.small)
            .opacity(shown ? 1 : 0)
            .task {
                try? await Task.sleep(for: Motion.spinnerDelay)
                withAnimation(Motion.swap) { shown = true }
            }
    }
}
