import DesignSystem
import SwiftUI
import TactAudio

/// Play, the time, who speaks when, and the speed.
struct PlayerBar: View {
    struct Stretch: Equatable {
        var start: Double
        var end: Double
        var color: Color
    }

    let player: TrackPlayer
    /// The recording's length, until the player has opened its audio.
    let length: Double
    let stretches: [Stretch]
    let seeked: () -> Void
    /// Where the bar is being dragged to.
    @State private var dragged: Double?

    private var duration: Double { player.duration > 0 ? player.duration : max(length, 1) }
    private var position: Double { dragged ?? player.position }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if player.isPlaying {
                    player.pause()
                } else {
                    player.play()
                }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10))
                    .frame(width: 30, height: 30)
                    .background(Palette.tile, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
            Text(Self.clock(position)).frame(minWidth: duration >= 3_600 ? 42 : 30, alignment: .leading)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Canvas { context, size in
                        for stretch in stretches {
                            let x = stretch.start / duration * size.width
                            let width = max(1, (stretch.end - stretch.start) / duration * size.width)
                            let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                            context.fill(Path(rect), with: .color(stretch.color.opacity(0.85)))
                        }
                    }
                    .background(Palette.track)
                    Rectangle().fill(Palette.played).frame(width: min(1, position / duration) * space.size.width)
                }
                .frame(height: 8)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragged = min(max(0, drag.location.x / space.size.width), 1) * duration
                    }
                    .onEnded { _ in
                        if let dragged {
                            seeked()
                            player.seek(to: dragged)
                        }
                        dragged = nil
                    })
            }
            .frame(height: 24)
            .accessibilityElement()
            .accessibilityLabel(tr("Position", "재생 위치"))
            .accessibilityValue(Self.clock(position))
            .accessibilityAdjustableAction { direction in
                player.seek(to: player.position + (direction == .increment ? 10 : -10))
            }
            Text(Self.clock(duration))
            Button { player.setRate(player.rate == 1 ? 1.5 : player.rate == 1.5 ? 2 : 1) } label: {
                Text(player.rate == 1.5 ? "1.5×" : "\(Int(player.rate))×").frame(width: 30, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Speed", "속도"))
        }
        .disabled(player.duration == 0)
        .textRole(.small)
        .monospacedDigit()
        .foregroundStyle(Palette.secondary)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// "1:04", "1:02:09"
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}
