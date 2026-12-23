import DesignSystem
import SwiftUI

extension PopoverModel.TileKind {
    /// Stands in for the tile's label.
    var icon: String {
        switch self {
        case .mode: "person.2"
        case .language: "globe"
        case .folder: "folder"
        }
    }

    /// What its "?" explains; a language needs none.
    var explanation: Explanation? {
        switch self {
        case .mode: .mode
        case .language: nil
        case .folder: .place
        }
    }
}

/// The "?" right after the timing word, wherever the word ends. The word itself takes the clicks.
struct TimingMark: View {
    @Environment(PopoverModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let title: String

    var body: some View {
        if settings.showsExplanations {
            Text(title)
                .font(.system(size: 12))
                .fixedSize()
                .foregroundStyle(.clear)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay(alignment: .trailing) {
                    ExplanationMark(about: .timing) { model.explaining = .timing }.offset(x: 20)
                }
        }
    }
}

/// The tiles' little dots: which of N options is picked. The picked dot moves forward, like the tile:
/// from the last option it slides off the right end while the next one comes in from the left, round and
/// round instead of running back to the start. After ← changed the meeting it goes round the other way,
/// with the value above it.
struct PositionDots: View {
    let position: Int
    let count: Int
    var direction = 1
    /// The position counted without wrapping: it grows by one for every step forward.
    @State private var turns: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let size: CGFloat = 4
    private let gap: CGFloat = 3

    init(position: Int, count: Int, direction: Int = 1) {
        self.position = position
        self.count = count
        self.direction = direction
        _turns = State(initialValue: position)
    }

    // More than this is wider than the tile.
    private var shown: Bool { (1...8).contains(count) }

    var body: some View {
        HStack(spacing: gap) {
            if shown {
                ForEach(0..<count, id: \.self) { _ in
                    Circle()
                        .fill(Palette.off)
                        .frame(width: size, height: size)
                }
            }
        }
        .overlay(alignment: .leading) {
            if shown {
                picked
            }
        }
        .frame(height: 4)
        .onChange(of: position) { old, new in
            guard count > 0 else {
                return
            }
            // With Reduce Motion the dot moves at once.
            let steps = direction < 0 ? -((old - new + count) % count) : (new - old + count) % count
            withAnimation(reduced ? nil : Motion.cycle) { turns += steps }
        }
        .onChange(of: count) { turns = position }
    }

    /// One picked dot for this lap and one each for the laps either side, so there is always one
    /// coming in while the other goes out.
    private var picked: some View {
        let lap = turns >= 0 ? turns / count : (turns - count + 1) / count
        return ZStack(alignment: .leading) {
            ForEach(lap - 1...lap + 1, id: \.self) { round in
                let place = turns - round * count
                // Shown only on the strip: one leaving fades out as it slides off the end, one arriving
                // fades in, instead of being cut in half at the edge.
                Circle()
                    .fill(Palette.on)
                    .frame(width: size, height: size)
                    .offset(x: CGFloat(place) * (size + gap))
                    .opacity((0..<count).contains(place) ? 1 : 0)
            }
        }
        .frame(width: CGFloat(count) * size + CGFloat(count - 1) * gap, alignment: .leading)
    }
}

/// One line of text that slides in when it changes, from the right unless `direction` is −1, like the
/// meeting slide. The old value is gone before it nears the tile's edge, and the new one shows only once
/// it is clear of it, so neither is ever seen cut off at the edge or beside the other. With Reduce
/// Motion it only fades.
struct SlidingText: View {
    let text: String
    /// A small symbol before the text that moves with it, like a folder's.
    var icon: String?
    let alignment: Alignment
    let direction: Int
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(_ text: String, icon: String? = nil, alignment: Alignment = .leading, direction: Int = 1) {
        self.text = text
        self.icon = icon
        self.alignment = alignment
        self.direction = direction
    }

    var body: some View {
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
            .transition(reduced ? .opacity : .slideThrough(direction))
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .softEdges(8)
    }
}

/// How the meeting's name and people change: the tiles' own short slide with a fast fade, behind soft
/// edges, so the old name is gone before the new one comes and neither is ever cut off at a hard edge.
/// It used to push the whole width inside a hard edge: both names showed at once, cut in half.
struct MeetingSlideMotion: ViewModifier {
    let direction: Int
    let reduced: Bool

    func body(content: Content) -> some View {
        content
            .transition(reduced ? .opacity : .slideThrough(direction))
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
        content
            .offset(x: -phase * distance)
            .opacity(max(0, 1 - abs(phase) * 2))
    }
}

extension AnyTransition {
    /// For `SlidingText`: in from the right and out to the left (or the other way for −1), fading fast
    /// so the two never overlap.
    static func slideThrough(_ direction: Int) -> AnyTransition {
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
