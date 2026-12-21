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
    private var shown: Bool { (2...8).contains(count) }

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
            withAnimation(reduced ? nil : Self.step) { turns += steps }
        }
        .onChange(of: count) { turns = position }
    }

    static let step = Animation.smooth(duration: 0.35)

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
