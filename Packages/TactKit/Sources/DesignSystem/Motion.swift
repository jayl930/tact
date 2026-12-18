import SwiftUI

/// Every movement in the window, by what it is for. Short, 0.12 to 0.3 s, and the same
/// kind of change always moves the same way. With Reduce Motion on, things only fade: nothing slides,
/// grows or moves.
public enum Motion {
    /// The pointer enters or leaves anything.
    public static let hover = Animation.easeOut(duration: 0.12)
    /// Another page from the sidebar: the new one fades in and rises 4 pt.
    public static let page = Animation.easeOut(duration: 0.18)
    /// A picked row's background moving to the next one picked, in the sidebar and the lists. The
    /// detail beside a list changes at once: a fade there made a big detail draw again on every frame.
    public static let selection = Animation.spring(duration: 0.25, bounce: 0)
    /// A segmented control's thumb moving to the choice.
    public static let segment = Animation.snappy(duration: 0.22)
    /// A view that slides over the page and back, like Teach voices.
    public static let push = Animation.spring(duration: 0.3, bounce: 0)
    /// One part of a line swapping for another, like a name's buttons for its field.
    public static let swap = Animation.easeOut(duration: 0.15)
    /// Something opening or closing in place: a delete question, a row added or removed, a list
    /// narrowed by search or a filter.
    public static let row = Animation.easeOut(duration: 0.2)
    /// A menu opening, and closing a little slower, like the system's.
    public static let menuIn = Animation.easeOut(duration: 0.12)
    public static let menuOut = Animation.easeOut(duration: 0.15)
    /// A filter chip coming in or going.
    public static let chip = Animation.easeOut(duration: 0.2)
    /// The line that moves while Tact waits for an answer it can't measure. The one motion that repeats.
    public static let waiting = Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true)
    /// How long "Saved" stays after a change is saved.
    public static let savedFor = Duration.milliseconds(1200)

    /// A new page: fades in in place; the old one goes at once, so the two never show together. It
    /// does not rise: every page's header sits in the same band, and a header that moves reads as a jump.
    public static func page(reduced _: Bool) -> AnyTransition {
        .asymmetric(insertion: .opacity, removal: .identity)
    }

    /// A view pushed over the page from the trailing edge, or the page coming back from the leading one.
    public static func push(from edge: Edge, reduced: Bool) -> AnyTransition {
        reduced ? AnyTransition.opacity : AnyTransition.move(edge: edge).combined(with: .opacity)
    }

    /// Something opening in place: it fades while the space for it opens.
    public static var reveal: AnyTransition { .opacity }

    /// A menu: fades in from 98 %, fades out.
    public static func menu(anchor: UnitPoint, reduced: Bool) -> AnyTransition {
        let appear: AnyTransition = reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: anchor))
        return .asymmetric(insertion: appear.animation(menuIn), removal: AnyTransition.opacity.animation(menuOut))
    }

    /// A filter chip: fades in from 90 %.
    public static func chip(reduced: Bool) -> AnyTransition {
        reduced ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.9))
    }
}

/// A picked row's background, which moves from row to row (`Motion.selection`) in the space that
/// `selectionSpace` gives. Without one, or with Reduce Motion on, it just appears.
public struct SelectionBackground: View {
    let color: Color
    let radius: CGFloat
    let id: AnyHashable
    @Environment(\.selectionSpace) private var space
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(_ color: Color, radius: CGFloat, id: AnyHashable = "selection") {
        self.color = color
        self.radius = radius
        self.id = id
    }

    public var body: some View {
        if let space, !reduced {
            // Only one highlight at a time: the one leaving goes at once. With the default fade it
            // stayed for the slide, carried to the new row over its name, and dimmed the name there.
            RoundedRectangle(cornerRadius: radius).fill(color).matchedGeometryEffect(id: id, in: space)
                .transition(.identity)
        } else {
            RoundedRectangle(cornerRadius: radius).fill(color)
        }
    }
}

extension EnvironmentValues {
    /// Where a list's `SelectionBackground` moves.
    @Entry public var selectionSpace: Namespace.ID?
}
