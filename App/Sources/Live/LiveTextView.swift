import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// The drawer with the live text in its panel.
struct LiveDrawerView: View {
    @Environment(LiveDrawer.self) private var drawer

    var body: some View {
        Drawer(drawer.geometry, state: drawer.state) {
            LiveTextView()
        }
    }
}

/// What has been said so far, the newest at the bottom, and nothing else: no names, no buttons. It follows
/// what is said until the user scrolls back, and again once they return to its end.
struct LiveTextView: View {
    /// A line as it is drawn.
    private struct Row: Identifiable {
        var line: LiveLine
        var gap: Double
        var strength: Double

        var id: LiveLine.ID { line.id }
    }

    /// What the text rolls up for.
    private struct Tail: Equatable {
        var count: Int
        var last: LiveLine.ID?
        var hasDots: Bool
        var note: String?
    }

    /// Someone talks, and nothing new came since this line.
    private struct Wait: Equatable {
        var last: LiveLine.ID?
    }

    @Environment(LiveTranscript.self) private var live
    @Environment(RecorderController.self) private var recorder
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var follows = true
    /// The text is rolling up for a new line.
    @State private var isRolling = false
    /// Another line came meanwhile.
    @State private var rollsAgain = false
    /// The user began to scroll meanwhile.
    @State private var isTouched = false
    @State private var isAtEnd = true
    /// The first line drawn, see `LiveLook.start`.
    @State private var start = 0
    /// It has waited for long enough to show the dots.
    @State private var waited: Wait?
    /// Lines that come from now on are new, and fade in.
    @State private var hasAppeared = false
    /// What was shown last, for when the recording ends and takes its text while the panel is still leaving.
    @State private var kept: (lines: [LiveLine], knowsSides: Bool) = ([], false)

    private static let height = DrawerGeometry.panel.height - 26
    /// How far down from the top the text fades.
    private static let fade: CGFloat = 26

    var body: some View {
        let shown = rows
        let tail = Tail(count: shown.count, last: shown.last?.id, hasDots: hasDots, note: note)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { row in
                    LiveRow(text: row.line.text, strength: row.strength, isNew: hasAppeared)
                        .padding(.top, CGFloat(row.gap))
                        // It fades in by itself, and one that goes is gone.
                        .transition(.identity)
                }
                if tail.hasDots {
                    LiveDots()
                        .padding(.top, shown.isEmpty ? 0 : 3)
                        .transition(Motion.arrival)
                }
                if let note = tail.note {
                    Text(note)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondary)
                        // Set like the lines above it.
                        .lineSpacing(4)
                        .padding(.vertical, 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, shown.isEmpty ? 0 : 9)
                        .transition(Motion.arrival)
                }
            }
            // Scrolled back to the start, the first line is clear of the fade.
            .padding(.top, Self.fade)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .bottomLeading)
            .animation(Motion.roll, value: tail)
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .onScrollGeometryChange(for: LiveSight.self) { geometry in
            LiveSight(top: geometry.visibleRect.minY, height: geometry.visibleRect.height, length: geometry.contentSize.height)
        } action: { old, new in
            follows = LiveSight.follows(follows, from: old, to: new, isRolling: isRolling)
            isAtEnd = new.isAtEnd
        }
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting {
                isTouched = true
            }
        }
        .frame(height: Self.height)
        // Old lines fade away under the top.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                Color.black
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Live captions", "실시간 자막"))
        .onAppear {
            start = LiveLook.start(of: lines.count, from: 0)
            keep()
            hasAppeared = true
        }
        .onChange(of: live.lines) { keep() }
        .onChange(of: tail) {
            if follows {
                roll()
            }
        }
        .task(id: wait) { await waitForText() }
        .task(id: shown.count) { await letGoOfOldLines() }
    }

    // MARK: Lines

    private var isRecording: Bool { recorder.state == .recording || recorder.state == .paused }

    private var lines: [LiveLine] { isRecording ? live.lines : kept.lines }

    private var knowsSides: Bool {
        guard isRecording, let mode = recorder.active?.mode else {
            return kept.knowsSides
        }
        return LiveLook.knowsSides(mode: mode, hasOtherSide: live.hasOtherSide)
    }

    private var rows: [Row] {
        let all = lines
        let sides = knowsSides
        let first = hasAppeared ? start : LiveLook.start(of: all.count, from: 0)
        return all.indices.dropFirst(first).map { index in
            let line = all[index]
            return Row(
                line: line,
                gap: LiveLook.gap(from: index > first ? all[index - 1].track : nil, to: line.track),
                strength: LiveLook.strength(of: line.track, isNewest: index == all.count - 1, knowsSides: sides)
            )
        }
    }

    private func keep() {
        if isRecording {
            kept = (live.lines, knowsSides)
        }
    }

    /// Rolls up to the end, and once more for what came on the way there. Also when it didn't get there: a
    /// trackpad's scroll that is still running out takes the movement over.
    private func roll(isSecondTry: Bool = false) {
        guard !isRolling else {
            rollsAgain = true
            return
        }
        isRolling = true
        rollsAgain = false
        isTouched = false
        withAnimation(Motion.roll) { position.scrollTo(edge: .bottom) }
        Task {
            if Motion.roll != nil {
                try? await Task.sleep(for: .seconds(Motion.rollSeconds))
            }
            isRolling = false
            if isTouched {
                follows = isAtEnd
            } else if follows, rollsAgain || !isAtEnd && !isSecondTry {
                roll(isSecondTry: !rollsAgain)
            }
        }
    }

    /// A long meeting is drawn from its last few hundred lines. The ones before go in a quiet moment, all
    /// of them out of sight, and never while the user has scrolled back among them.
    private func letGoOfOldLines() async {
        guard LiveLook.start(of: lines.count, from: start) != start else {
            return
        }
        try? await Task.sleep(for: Motion.savedFor)
        guard !Task.isCancelled, follows else {
            return
        }
        var atOnce = Transaction()
        atOnce.disablesAnimations = true
        withTransaction(atOnce) {
            start = LiveLook.start(of: lines.count, from: start)
            position.scrollTo(edge: .bottom)
        }
    }

    // MARK: While there is no text

    /// Someone is talking, and their line isn't there yet.
    private var wait: Wait? {
        live.state == .listening && !live.speaking.isEmpty ? Wait(last: live.lines.last?.id) : nil
    }

    /// They stay when the talking stops and give their place to the line: gone before it, the text would drop
    /// by a line and come up again.
    private var hasDots: Bool {
        guard live.state == .listening, let waited else {
            return false
        }
        return waited.last == live.lines.last?.id
    }

    private func waitForText() async {
        guard let wait else {
            // Not everything that is heard becomes a line.
            if waited != nil {
                try? await Task.sleep(for: Motion.quiet)
                if !Task.isCancelled {
                    waited = nil
                }
            }
            return
        }
        guard waited != wait else {
            return
        }
        waited = nil
        try? await Task.sleep(for: Motion.quiet)
        if !Task.isCancelled {
            waited = wait
        }
    }

    private var note: String? {
        guard isRecording else {
            return nil
        }
        return switch live.state {
        case .unavailable: tr("Live captions aren't available for this recording.", "이 녹음에서는 실시간 자막을 사용할 수 없어요.")
        case .tooWarm: tr("Live captions will resume once your Mac cools down.", "Mac 온도가 내려가면 이어서 표시돼요.")
        // The model is still being prepared.
        case .off: tr("Preparing live captions…", "실시간 자막을 준비하고 있어요.")
        case .starting, .listening, .paused: nil
        }
    }
}

/// One line. A new one fades in, and it steps back once another is the newest.
private struct LiveRow: View {
    let text: String
    let strength: Double
    @State private var isIn: Bool

    init(text: String, strength: Double, isNew: Bool) {
        self.text = text
        self.strength = strength
        _isIn = State(initialValue: !isNew)
    }

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            // 20 pt from line to line, also from one row to the next.
            .lineSpacing(4)
            .padding(.vertical, 2)
            .foregroundStyle(Palette.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(isIn ? strength : 0)
            .animation(Motion.line, value: isIn ? strength : 0)
            .onAppear { isIn = true }
    }
}

/// Words are on their way.
private struct LiveDots: View {
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().frame(width: 3.5, height: 3.5)
            }
        }
        .foregroundStyle(Palette.text)
        .opacity(0.45)
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Someone is talking", "말하고 있어요"))
    }
}
