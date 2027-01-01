import SwiftUI

/// A line of text that fades over to the next one in its place (`Motion.fade`), like a speaker's number in
/// the live text once their name is known. Each keeps its own width meanwhile, so neither is cut, and in a
/// frame as wide as the line nothing beside it moves. A fade: it plays with Reduce Motion too.
public struct FadingText: View {
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .lineLimit(1)
                .id(text)
                .transition(Motion.dissolve)
        }
        .animation(Motion.fade, value: text)
        // Both go along when the line moves meanwhile. Without this the one that leaves stays behind.
        .geometryGroup()
    }
}
