import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// Play, the time, and the speed, over one plain bar (R5Player, option E). The button at the end opens
/// one thin lane per speaker above it: where each one spoke, and for how long. Whether the lanes are
/// open is remembered.
struct PlayerBar: View {
    /// One speaker's lane, or the lane that gathers everyone past the fifth.
    struct Lane: Identifiable {
        /// The speaker's index, or -1 for the lane of the others.
        var id: Int
        var name: String
        var person: Person?
        var number: Int
        var talk: Double
        var stretches: [ClosedRange<Double>]
    }

    let player: TrackPlayer
    /// The recording's length, until the player has opened its audio.
    let length: Double
    let lanes: [Lane]
    let seeked: () -> Void
    /// Where the bar is being dragged to.
    @State private var dragged: Double?
    @AppStorage("playerLanes") private var showsLanes = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    /// The columns either side of the bar, so each lane lines up with it.
    private let side: CGFloat = 120
    private var duration: Double { player.duration > 0 ? player.duration : max(length, 1) }
    private var position: Double { dragged ?? player.position }

    var body: some View {
        VStack(spacing: 0) {
            if showsLanes, !lanes.isEmpty {
                laneRows
                    .transition(Motion.reveal)
            }
            controls
        }
        .animation(reduced ? nil : Motion.row, value: showsLanes)
        .textRole(.small)
        .monospacedDigit()
        .foregroundStyle(Palette.secondary)
        .padding(.horizontal, Metrics.inset)
        .overlay(alignment: .top) { Hairline() }
    }

    private var controls: some View {
        HStack(spacing: Space.medium) {
            HStack(spacing: Space.medium) {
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
                .buttonStyle(.pressableIcon)
                .accessibilityLabel(player.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
                .help(tr("Space · ← → 5 seconds", "Space · ← → 5초"))
                Text(Self.clock(position))
            }
            .frame(width: side, alignment: .leading)
            bar
            HStack(spacing: Space.small) {
                Text(Self.clock(duration))
                Button { player.setRate(player.rate == 1 ? 1.5 : player.rate == 1.5 ? 2 : 1) } label: {
                    Text(player.rate == 1.5 ? "1.5×" : "\(Int(player.rate))×").frame(width: 30, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(tr("Speed", "속도"))
                Spacer(minLength: 0)
                if !lanes.isEmpty {
                    lanesButton
                }
            }
            .frame(width: side, alignment: .leading)
        }
        .disabled(player.duration == 0)
        .padding(.vertical, 10)
    }

    /// One color: what was played is bright, the rest is a quiet track.
    private var bar: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.control)
                Capsule().fill(Palette.text).frame(width: min(1, position / duration) * space.size.width)
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragged = min(max(0, drag.location.x / space.size.width), 1) * duration
                }
                .onEnded { _ in
                    if let dragged {
                        seek(to: dragged)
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
    }

    private var lanesButton: some View {
        Button { showsLanes.toggle() } label: {
            LanesGlyph()
                .stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                .frame(width: 14, height: 14)
                .foregroundStyle(showsLanes ? Palette.text : Palette.secondary)
        }
        .buttonStyle(ActionStyle(kind: .quiet, square: true))
        .background(showsLanes ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .help(tr("Speaker lanes", "참석자별 구간"))
        .accessibilityLabel(tr("Speaker lanes", "참석자별 구간"))
        .accessibilityAddTraits(showsLanes ? .isSelected : [])
    }

    // MARK: Lanes

    private var laneRows: some View {
        let now = position
        let current = lanes.first { lane in lane.stretches.contains { $0.contains(now) } }?.id
        return VStack(spacing: Space.tight) {
            ForEach(lanes) { lane in
                let speaking = lane.id == current
                HStack(spacing: Space.medium) {
                    HStack(spacing: 6) {
                        if lane.id >= 0 {
                            SpeakerAvatar(person: lane.person, number: lane.number, size: 12,
                                          background: Palette.off, foreground: Palette.text)
                        } else {
                            Color.clear.frame(width: 12, height: 12)
                        }
                        Text(lane.name)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(speaking ? Palette.text : Palette.secondary)
                    }
                    .frame(width: side, alignment: .leading)
                    track(lane, speaking: speaking)
                    Text(AppLanguage.current.length(lane.talk))
                        .frame(width: side, alignment: .leading)
                }
                .frame(height: 14)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(lane.name), \(AppLanguage.current.length(lane.talk))")
            }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: current)
        .padding(.top, Space.medium)
        .padding(.bottom, 2)
    }

    /// Where one speaker spoke: grey, and bright while they are the one speaking. A click plays from there.
    private func track(_ lane: Lane, speaking: Bool) -> some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                stretches(lane, color: Palette.off)
                stretches(lane, color: Palette.text).opacity(speaking ? 1 : 0)
                Rectangle()
                    .fill(Palette.played)
                    .frame(width: 1)
                    .offset(x: min(1, position / duration) * space.size.width)
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                seek(to: min(max(0, point.x / space.size.width), 1) * duration)
            }
        }
    }

    private func stretches(_ lane: Lane, color: Color) -> some View {
        Canvas { context, size in
            for stretch in lane.stretches {
                let x = stretch.lowerBound / duration * size.width
                let width = max(1, (stretch.upperBound - stretch.lowerBound) / duration * size.width)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: 1),
                             with: .color(color))
            }
        }
        .frame(height: 4)
    }

    private func seek(to time: Double) {
        seeked()
        player.seek(to: time)
    }

    /// "1:04", "1:02:09"
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

extension PlayerBar {
    /// A lane per speaker, most talk first. Past five, the rest share one "N others" lane. Speech
    /// shorter than 0.3 s isn't drawn.
    static func makeLanes(
        _ result: MeetingResult,
        name: (Speaker) -> String,
        person: (Speaker) -> Person?,
        number: (Speaker) -> Int
    ) -> [Lane] {
        var parts: [Int: [ClosedRange<Double>]] = [:]
        for segment in result.segments where segment.end - segment.start >= 0.3 {
            parts[segment.speaker, default: []].append(segment.start...segment.end)
        }
        let talk = { (stretches: [ClosedRange<Double>]) -> Double in stretches.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
        let lanes = result.speakers.compactMap { speaker -> Lane? in
            guard let stretches = parts[speaker.index] else { return nil }
            return Lane(id: speaker.index, name: name(speaker), person: person(speaker), number: number(speaker),
                        talk: talk(stretches), stretches: stretches)
        }
        .sorted { $0.talk > $1.talk }
        guard lanes.count > 5 else { return lanes }
        let rest = lanes.dropFirst(5)
        let stretches = rest.flatMap { $0.stretches }.sorted { $0.lowerBound < $1.lowerBound }
        let others = Lane(id: -1, name: tr("\(rest.count) others", "그 외 \(rest.count)명"), person: nil, number: 0,
                          talk: talk(stretches), stretches: stretches)
        return Array(lanes.prefix(5)) + [others]
    }
}

/// The lanes button's mark: three rows of short dashes.
private struct LanesGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 12
        var path = Path()
        for (y, dashes) in [(2.0, [(0.0, 5.0), (7.0, 12.0)]), (6.0, [(0.0, 3.0), (5.0, 12.0)]), (10.0, [(0.0, 8.0), (10.0, 12.0)])] {
            for (from, to) in dashes {
                path.move(to: CGPoint(x: rect.minX + from * unit, y: rect.minY + y * unit))
                path.addLine(to: CGPoint(x: rect.minX + to * unit, y: rect.minY + y * unit))
            }
        }
        return path
    }
}
