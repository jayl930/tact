import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// The speaker whose words are shown alone, and where they talk: the only places that play meanwhile.
struct SpokenAlone: Equatable {
    let group: SpeakerGroup
    let stretches: [ClosedRange<Double>]

    init(_ group: SpeakerGroup, in result: MeetingResult) {
        self.group = group
        stretches = Transcript.stretches(of: group, in: result)
    }
}

/// The player's bar while one speaker is shown alone: where they talk on a paler track, bright as far as it
/// was played.
struct SpokenBar: View {
    let stretches: [ClosedRange<Double>]
    let duration: Double
    /// How far playback is, in points.
    let x: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Palette.control).opacity(0.45)
            Marks(stretches: stretches, duration: duration, color: Palette.off).equatable()
            // The same drawing again, cut off where playback is, so that it isn't drawn anew as that moves.
            Marks(stretches: stretches, duration: duration, color: Palette.text).equatable()
                .mask(alignment: .leading) { Rectangle().frame(width: max(0, x)) }
        }
        .clipShape(Capsule())
    }

    /// All stretches as one shape: a long meeting has hundreds.
    private struct Marks: View, Equatable {
        let stretches: [ClosedRange<Double>]
        let duration: Double
        let color: Color

        var body: some View {
            Canvas { context, size in
                var path = Path()
                for stretch in stretches {
                    let x = stretch.lowerBound / duration * size.width
                    let width = max(1, (stretch.upperBound - stretch.lowerBound) / duration * size.width)
                    path.addRect(CGRect(x: x, y: 0, width: width, height: size.height))
                }
                context.fill(path, with: .color(color))
            }
        }
    }
}

/// Has the player play only where one speaker talks, as long as they are shown alone. It follows the
/// transcript: a segment given to someone else no longer plays.
struct PlaysAlone: ViewModifier {
    let player: TrackPlayer
    let stretches: [ClosedRange<Double>]?

    func body(content: Content) -> some View {
        content.onChange(of: stretches, initial: true) { player.playOnly(stretches) }
    }
}
