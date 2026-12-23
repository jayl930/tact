import SwiftUI

/// One line of text that slides in when it changes, from the right unless `direction` is −1, like the
/// meeting slide. The old value is gone before it nears the tile's edge, and the new one shows only once
/// it is clear of it, so neither is ever seen cut off at the edge or beside the other. With Reduce
/// Motion the new value fades in where it is and the old one is gone at once (`Motion.arrival`): fading
/// across, the two stood on each other and neither could be read.
public struct SlidingText: View {
    let text: String
    /// A small symbol before the text that moves with it, like a folder's.
    var icon: String?
    let alignment: Alignment
    let direction: Int
    @Environment(\.reducesMotion) private var reduced

    public init(_ text: String, icon: String? = nil, alignment: Alignment = .leading, direction: Int = 1) {
        self.text = text
        self.icon = icon
        self.alignment = alignment
        self.direction = direction
    }

    public var body: some View {
        ZStack(alignment: alignment) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                }
                Text(text)
                    .lineLimit(1)
            }
            .id(text)
            .transition(reduced ? Motion.arrival : .slideThrough(direction))
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .softEdges(8)
    }
}

/// How the meeting's name and people change: the tiles' own short slide with a fast fade, behind soft
/// edges, so the old name is gone before the new one comes and neither is ever cut off at a hard edge.
/// It used to push the whole width inside a hard edge: both names showed at once, cut in half. With
/// Reduce Motion the new one fades in where it is and the old one is gone at once, as in `SlidingText`.
public struct MeetingSlideMotion: ViewModifier {
    let direction: Int
    @Environment(\.reducesMotion) private var reduced

    public init(direction: Int) {
        self.direction = direction
    }

    public func body(content: Content) -> some View {
        content
            .transition(reduced ? Motion.arrival : .slideThrough(direction))
            .softEdges(12)
    }
}

/// A short slide to the left with a quick fade: out of sight halfway through the move.
private struct SlideThrough: ViewModifier, Animatable {
    /// -1 arriving from the right, 0 in place, 1 gone to the left.
    var phase: CGFloat
    private let distance: CGFloat = 16

    nonisolated var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func body(content: Content) -> some View {
        // On its own line, with its type: inside `opacity`, the compiler CI uses on macOS 15 could not
        // tell whether to multiply as CGFloat or as Double.
        let strength: CGFloat = max(0, 1 - abs(phase) * 2)
        return content
            .offset(x: -phase * distance)
            .opacity(Double(strength))
    }
}

extension AnyTransition {
    /// For `SlidingText`: in from the right and out to the left (or the other way for −1), fading fast
    /// so the two never overlap.
    public static func slideThrough(_ direction: Int) -> AnyTransition {
        let way = CGFloat(direction < 0 ? -1 : 1)
        return .asymmetric(
            insertion: .modifier(active: SlideThrough(phase: -way), identity: SlideThrough(phase: 0)),
            removal: .modifier(active: SlideThrough(phase: way), identity: SlideThrough(phase: 0))
        )
    }
}

extension View {
    /// Fades out over `width` just past the leading and trailing edges, so nothing sliding by is cut off
    /// at a hard edge.
    fileprivate func softEdges(_ width: CGFloat) -> some View {
        mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
            }
            .padding(.horizontal, -width)
        }
    }
}
