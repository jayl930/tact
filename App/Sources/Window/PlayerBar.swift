import AppKit
import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// Play, the time played, and the speed, over one plain bar. The button at the end opens one thin
/// lane per speaker above it: where each one spoke, and for how long. Whether the lanes are open is
/// remembered. While they are open, the time of day of the place being played rides over the bar.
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

    @Environment(RecorderController.self) private var recorder
    let player: TrackPlayer
    /// The recording's length, until the player has opened its audio.
    let length: Double
    let lanes: [Lane]
    /// Where the speaker who is shown alone talks: only that plays. Nil while everyone is shown.
    var alone: [ClosedRange<Double>]?
    /// The time of day at a place in the audio, or nil when it can't be told.
    let timeOfDay: (Double) -> Date?
    let seeked: () -> Void
    /// Where the bar is being dragged to.
    @State private var dragged: Double?
    /// The lane of who is speaking.
    @State private var speaking: Int?
    /// Remembered in the defaults. Kept as state, not @AppStorage: a defaults change reaches the view
    /// outside the click's animation, so the transcript above jumped to its new height in one frame.
    @State private var showsLanes = UserDefaults.standard.bool(forKey: "playerLanes")

    private static let button: CGFloat = 30
    private static let avatar: CGFloat = 12
    private var duration: Double { player.duration > 0 ? player.duration : max(length, 1) }
    /// Right to the second, which is all the clock shows: the bar itself moves by its own timeline.
    private var position: Double { dragged ?? player.position }
    private var open: Bool { showsLanes && !lanes.isEmpty }
    /// Nothing starts to play while recording: the mic would record it. Pause always works.
    private var rests: Bool { recorder.isRecording && !player.isPlaying }
    /// What a ▶ that rests says, here and beside a paragraph.
    static var whyItRests: String { tr("You can't play notes while recording.", "녹음 중에는 재생할 수 없어요") }

    var body: some View {
        let columns = Columns(lanes: lanes, duration: duration, open: open)
        VStack(spacing: 0) {
            if open {
                laneRows(columns)
                    .transition(Motion.reveal)
            }
            controls(columns)
        }
        .animation(Motion.expand, value: open)
        .textRole(.small)
        .monospacedDigit()
        .foregroundStyle(Palette.secondary)
        .padding(.horizontal, Metrics.inset)
        // While the height animates, the lanes show only inside the bar's moving top edge, and the bar
        // covers the transcript's last lines instead of the two drawing over each other.
        .background(Palette.background)
        .clipped()
        .overlay(alignment: .top) { Hairline() }
        .background {
            if open {
                SpeakerTracker(player: player, dragged: dragged, lanes: lanes, speaking: $speaking)
            }
        }
        .modifier(PlaysAlone(player: player, stretches: alone))
    }

    /// The widths either side of the bar, so each lane lines up with it and nothing leaves a gap:
    /// on the left, play and the time (and with the lanes, the longest name); on the right, the speed
    /// and the lanes button (and each one's talk).
    @MainActor
    private struct Columns {
        var time: CGFloat
        var left: CGFloat
        var speed: CGFloat
        var right: CGFloat

        init(lanes: [Lane], duration: Double, open: Bool) {
            let digits = NSFont.monospacedDigitSystemFont(ofSize: TextRole.small.size, weight: .regular)
            let plain = NSFont.systemFont(ofSize: TextRole.small.size)
            func width(_ text: String, _ font: NSFont) -> CGFloat {
                ceil((text as NSString).size(withAttributes: [.font: font]).width)
            }
            time = width(PlayerBar.clock(duration), digits)
            speed = width("1.5×", digits)
            let controls = PlayerBar.button + Space.medium + time
            let names = lanes.map { width($0.name, plain) }.max() ?? 0
            left = open ? max(controls, min(PlayerBar.avatar + 6 + names, 160)) : controls
            let talk = lanes.map { width(AppLanguage.current.length($0.talk), digits) }.max() ?? 0
            let buttons = speed + (lanes.isEmpty ? 0 : Space.small + Metrics.control)
            right = open ? max(buttons, talk) : buttons
        }
    }

    private func controls(_ columns: Columns) -> some View {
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
                        .symbolSwap(player.isPlaying)
                        .frame(width: Self.button, height: Self.button)
                        .background(Palette.tile, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.pressableIcon)
                .disabled(rests)
                .opacity(rests ? 0.4 : 1)
                .accessibilityLabel(player.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
                .help(rests ? Self.whyItRests : tr("Space · ← → 5 seconds", "Space · ← → 5초"))
                Text(Self.clock(position))
                    .foregroundStyle(Palette.text)
                    .frame(width: columns.time, alignment: .leading)
            }
            .frame(width: columns.left, alignment: .leading)
            bar
            HStack(spacing: Space.small) {
                Button { player.setRate(player.rate == 1 ? 1.5 : player.rate == 1.5 ? 2 : 1) } label: {
                    Text(player.rate == 1.5 ? "1.5×" : "\(Int(player.rate))×")
                        .frame(width: columns.speed, height: 24, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(tr("Speed", "속도"))
                if !lanes.isEmpty {
                    Spacer(minLength: 0)
                    lanesButton
                }
            }
            .frame(width: columns.right, alignment: .leading)
        }
        .disabled(player.duration == 0)
        .padding(.top, open ? Space.standard : 10)
        .padding(.bottom, 10)
    }

    /// One color: what was played is bright, the rest is a quiet track. With the lanes open, the time
    /// of day rides over where it is playing.
    private var bar: some View {
        GeometryReader { space in
            TimelineView(moving(across: space.size.width)) { timeline in
                let now = dragged ?? player.position(at: timeline.date.continuous)
                let x = min(1, now / duration) * space.size.width
                Group {
                    if let alone {
                        SpokenBar(stretches: alone, duration: duration, x: x)
                    } else {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.control)
                            Capsule().fill(Palette.text).frame(width: x)
                        }
                    }
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    if open, let date = timeOfDay(now) {
                        TimeOfDay(text: AppLanguage.current.clock(date), x: x, width: space.size.width)
                            .transition(Motion.reveal)
                    }
                }
            }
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
            player.skip(by: direction == .increment ? 10 : -10)
        }
    }

    /// Drawn again only when it has moved half a pixel: in an hour's recording that is about once a second,
    /// and on every frame it was most of what playing cost. A short one still glides.
    private func moving(across width: CGFloat) -> AnimationTimelineSchedule {
        let step = duration / max(1, Double(width)) / 4 / Double(player.rate)
        return .animation(minimumInterval: min(max(step, 1.0 / 60), 0.5), paused: !player.isPlaying || dragged != nil)
    }

    /// "오후 3:35" over the bar, centered on where it plays and kept inside the bar at either end.
    @MainActor
    private struct TimeOfDay: View {
        let text: String
        let x: CGFloat
        let width: CGFloat

        var body: some View {
            let half = ceil((text as NSString).size(withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: TextRole.small.size, weight: .regular),
            ]).width / 2)
            Text(text)
                .foregroundStyle(Palette.text)
                .fixedSize()
                .position(x: min(max(x, half), max(half, width - half)), y: -4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var lanesButton: some View {
        // The text above gives the lanes their room in the same animation, instead of jumping first.
        Button {
            withAnimation(Motion.expand) { showsLanes.toggle() }
            UserDefaults.standard.set(showsLanes, forKey: "playerLanes")
        } label: {
            LanesGlyph()
                .stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                .frame(width: 14, height: 14)
                .foregroundStyle(showsLanes ? Palette.text : Palette.secondary)
        }
        .buttonStyle(ActionStyle(kind: .quiet, square: true))
        .background(showsLanes ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .help(tr("Speaker lanes", "참여자별 구간"))
        .accessibilityLabel(tr("Speaker lanes", "참여자별 구간"))
        .accessibilityAddTraits(showsLanes ? .isSelected : [])
    }

    // MARK: Lanes

    private func laneRows(_ columns: Columns) -> some View {
        VStack(spacing: Space.tight) {
            ForEach(lanes) { lane in
                let speaking = lane.id == self.speaking
                HStack(spacing: Space.medium) {
                    HStack(spacing: 6) {
                        if lane.id >= 0 {
                            SpeakerAvatar(person: lane.person, number: lane.number, size: Self.avatar,
                                          background: Palette.off, foreground: Palette.text)
                        } else {
                            Color.clear.frame(width: Self.avatar, height: Self.avatar)
                        }
                        Text(lane.name)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(speaking ? Palette.text : Palette.secondary)
                            .animation(Motion.swap, value: speaking)
                    }
                    .frame(width: columns.left, alignment: .leading)
                    track(lane, speaking: speaking)
                    Text(AppLanguage.current.length(lane.talk))
                        .frame(width: columns.right, alignment: .leading)
                }
                .frame(height: 14)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(lane.name), \(AppLanguage.current.length(lane.talk))")
            }
        }
        .padding(.top, Space.medium)
    }

    /// Where one speaker spoke: grey, and bright while they are the one speaking. A click plays from there.
    private func track(_ lane: Lane, speaking: Bool) -> some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Stretches(places: lane.stretches, duration: duration, color: Palette.off).equatable()
                // Only this fades, not the line over it: that one goes with the bar below.
                Stretches(places: lane.stretches, duration: duration, color: Palette.text).equatable()
                    .opacity(speaking ? 1 : 0)
                    .animation(Motion.swap, value: speaking)
                TimelineView(moving(across: space.size.width)) { timeline in
                    let now = dragged ?? player.position(at: timeline.date.continuous)
                    Rectangle()
                        .fill(Palette.played)
                        .frame(width: 1)
                        .offset(x: min(1, now / duration) * space.size.width)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                seek(to: min(max(0, point.x / space.size.width), 1) * duration)
            }
        }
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

/// Where a lane's speaker spoke. Equatable, so it isn't drawn again as the playback moves over it.
private struct Stretches: View, Equatable {
    let places: [ClosedRange<Double>]
    let duration: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            for place in places {
                let x = place.lowerBound / duration * size.width
                let width = max(1, (place.upperBound - place.lowerBound) / duration * size.width)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: 1),
                             with: .color(color))
            }
        }
        .frame(height: 4)
    }
}

/// Turns the playing time into the lane of who is speaking, or while the bar is dragged, who spoke there.
private struct SpeakerTracker: View {
    let player: TrackPlayer
    let dragged: Double?
    let lanes: [PlayerBar.Lane]
    @Binding var speaking: Int?

    private struct Key: Equatable {
        var places: [[ClosedRange<Double>]]
        var dragged: Double?
    }

    var body: some View {
        Color.clear
            .onChange(of: Key(places: lanes.map(\.stretches), dragged: dragged), initial: true) {
                let show = { [lanes, shown = $speaking] (now: Double) in
                    let lane = lanes.first { lane in lane.stretches.contains { $0.contains(now) } }?.id
                    if shown.wrappedValue != lane {
                        shown.wrappedValue = lane
                    }
                }
                if let dragged {
                    player.unfollow("lanes")
                    show(dragged)
                } else {
                    player.follow("lanes", show)
                }
            }
            .onDisappear { player.unfollow("lanes") }
    }
}

private extension Date {
    /// This moment on the continuous clock, which the player reads its time by.
    var continuous: ContinuousClock.Instant {
        .now.advanced(by: .seconds(timeIntervalSinceNow))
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
        let groups = result.groups
        let mains = Dictionary(groups.flatMap { group in group.voices.map { ($0.index, group.main.index) } }) { first, _ in first }
        for segment in result.segments where segment.end - segment.start >= 0.3 {
            parts[mains[segment.speaker] ?? segment.speaker, default: []].append(segment.start...segment.end)
        }
        let talk = { (stretches: [ClosedRange<Double>]) -> Double in stretches.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
        let lanes = groups.map(\.main).compactMap { speaker -> Lane? in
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
