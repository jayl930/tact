import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// The live text in its panel, or the tab it is folded into.
struct LiveDrawerView: View {
    @Environment(LiveDrawer.self) private var drawer

    var body: some View {
        Drawer(drawer.state) {
            LiveTextView()
        }
    }
}

/// What has been said so far and by whom, the newest at the bottom, and nothing else: no buttons. It
/// follows what is said until the user scrolls back, and again once they return to its end.
struct LiveTextView: View {
    /// All there is to show.
    private struct Said: Equatable {
        var lines: [LiveLine] = []
        var names = LiveNames()
        var knowsSides = false
    }

    /// What the text rolls up for.
    private struct Tail: Equatable {
        var count: Int
        var last: LiveLine.ID?
        /// A label that comes late makes the text longer too.
        var headroom: Double
        var hasDots: Bool
        var note: String?
    }

    /// All that the text's length comes from, in a panel of one size.
    private struct Words: Equatable {
        var said: Said
        var hasDots: Bool
        var note: String?
    }

    /// Someone talks, and nothing new came since this line.
    private struct Wait: Equatable {
        var last: LiveLine.ID?
    }

    @Environment(LiveDrawer.self) private var drawer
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
    /// Only the last lines are drawn while the panel is resized, see `LiveLook.recent`.
    @State private var drawsFew = false
    /// The text when the last resize ended, see `isHeld`.
    @State private var resized: Words?
    /// It has waited for long enough to show the dots.
    @State private var waited: Wait?
    /// Lines that come from now on are new, and fade in.
    @State private var hasAppeared = false
    /// What was shown last, for when the recording ends and takes its text while the panel is still leaving.
    @State private var kept = Said()

    /// How far down from the top the text fades.
    private static let fade: CGFloat = 26
    /// How far up from the bottom it fades while it is scrolled back. The lowest panel still has a whole line
    /// between the two.
    private static let lowerFade: CGFloat = 16

    var body: some View {
        let said = said
        let shown = rows(of: said)
        let tail = Tail(
            count: shown.count, last: shown.last?.id, headroom: LiveLook.headroom(shown), hasDots: hasDots, note: note
        )
        GeometryReader { space in
            text(shown, tail, height: space.size.height)
        }
        // Old lines fade away under the top, and scrolled back, the next ones at the bottom.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.lowerFade)
                }
                // Not `isAtEnd`: that is false for a moment whenever a new line rolls in.
                .overlay { Color.black.opacity(follows ? 1 : 0).animation(Motion.swap, value: follows) }
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Live captions", "실시간 자막"))
        .onAppear {
            start = LiveLook.start(of: said.lines.count, from: 0)
            keep()
            hasAppeared = true
        }
        .onChange(of: said) { keep() }
        .onChange(of: tail) {
            if follows, !drawer.isResizing {
                roll()
            }
        }
        .onChange(of: drawer.isResizing) { resizingChanged() }
        .task(id: wait) { await waitForText() }
        .task(id: shown.count) { await letGoOfOldLines() }
    }

    /// The lines and what is under them, in a box of this height.
    private func text(_ shown: [LiveRow], _ tail: Tail, height: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { row in
                    LiveLineView(row: row, isNew: hasAppeared && row.isRecent)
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
            // As tall as its box during a resize that follows: lines that don't fit are out at the top, and the
            // end is in its place in the same frame, with nothing to scroll there.
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: drawsFew ? height : nil, alignment: .bottomLeading)
            .animation(drawer.isResizing ? nil : Motion.roll, value: tail)
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        // Held at its end while its box changes, in the same frame. Otherwise a new line rolls in.
        .defaultScrollAnchor(isHeld ? .bottom : nil, for: .sizeChanges)
        .onScrollGeometryChange(for: LiveSight.self) { geometry in
            LiveSight(top: geometry.visibleRect.minY, height: geometry.visibleRect.height,
                      length: geometry.contentSize.height, width: geometry.visibleRect.width)
        } action: { old, new in
            follows = LiveSight.follows(follows, from: old, to: new, isRolling: isRolling)
            isAtEnd = new.isAtEnd
            if follows, !isAtEnd, !new.hasSize(of: old) {
                atOnce { position.scrollTo(edge: .bottom) }
            }
        }
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting {
                isTouched = true
            }
        }
    }

    // MARK: Lines

    private var isRecording: Bool { recorder.state == .recording || recorder.state == .paused }

    private var said: Said {
        isRecording ? Said(lines: live.lines, names: live.names, knowsSides: live.knowsSides) : kept
    }

    private func rows(of said: Said) -> [LiveRow] {
        var first = hasAppeared ? start : LiveLook.start(of: said.lines.count, from: 0)
        if drawsFew {
            first = LiveLook.recent(of: said.lines.count, from: first)
        }
        return LiveLook.rows(said.lines, from: first, names: said.names, knowsSides: said.knowsSides)
    }

    private func keep() {
        if isRecording {
            kept = said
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
        guard LiveLook.start(of: said.lines.count, from: start) != start else {
            return
        }
        try? await Task.sleep(for: Motion.savedFor)
        guard !Task.isCancelled, follows else {
            return
        }
        atOnce {
            start = LiveLook.start(of: said.lines.count, from: start)
            position.scrollTo(edge: .bottom)
        }
    }

    /// While it follows, the lines out of sight are left out of a resize: they would be laid out again at
    /// every step. Scrolled back, all of them stay, because any of them may be what is being read.
    private func resizingChanged() {
        let draws = drawer.isResizing && follows
        if drawsFew != draws {
            atOnce {
                drawsFew = draws
                resized = draws ? nil : words
                position.scrollTo(edge: .bottom)
            }
        }
        // For what came meanwhile, and to be sure of the end.
        if follows, !drawer.isResizing {
            roll()
        }
    }

    private var words: Words { Words(said: said, hasDots: hasDots, note: note) }

    /// Held at its end: during a resize, and after it until something new comes, because the lines that were
    /// left out come back then.
    private var isHeld: Bool {
        follows && (drawer.isResizing || drawsFew || resized == words)
    }

    private func atOnce(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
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

/// One line, under who says it. A new one fades in, and it steps back once another is the newest.
private struct LiveLineView: View {
    let row: LiveRow
    let isNew: Bool
    @State private var isIn: Bool

    init(row: LiveRow, isNew: Bool) {
        self.row = row
        self.isNew = isNew
        _isIn = State(initialValue: !isNew)
    }

    var body: some View {
        let name = row.label?.text(.current)
        VStack(alignment: .leading, spacing: 0) {
            if let name, row.showsLabel {
                LiveNameView(name: name, isNew: isNew)
                    // It fades in by itself, and is gone at once.
                    .transition(.identity)
            }
            Text(row.line.text)
                .font(.system(size: 13))
                // 20 pt from line to line, also from one row to the next.
                .lineSpacing(4)
                .padding(.vertical, 2)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                // Only this: in a resize its words went to their new places slowly, over the next line.
                .animation(Motion.line) { $0.opacity(isIn ? row.strength : 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { isIn = true }
        // Whose line it is, also where that isn't written again.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel([name, row.line.text].compactMap(\.self).joined(separator: ", "))
    }
}

/// Who says the lines under it. It fades in with its line, or later when that is known later, and a number
/// that turns into a name fades over to it in its place.
private struct LiveNameView: View {
    let name: String
    @State private var isIn: Bool

    init(name: String, isNew: Bool) {
        self.name = name
        _isIn = State(initialValue: !isNew)
    }

    var body: some View {
        FadingText(name)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The last point is under it.
            .frame(height: CGFloat(LiveLook.labelHeight) - 1)
            .padding(.bottom, 1)
            .animation(Motion.line) { $0.opacity(isIn ? 0.55 : 0) }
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
