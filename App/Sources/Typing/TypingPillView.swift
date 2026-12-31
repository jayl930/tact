import AppKit
import DesignSystem
import Observation
import SwiftUI

/// How the pill is drawn right now, for its view. `TypingPanelController` moves it.
@MainActor
@Observable
final class PillDrawing {
    var look = PillLook(stage: .listening, step: .waiting)
    /// How often it came up. Each time it is another view: the note it went with the last time would still be
    /// fading in this one.
    var turn = 0
}

struct PillLook: Equatable {
    /// What moves it to where it is.
    enum Step {
        /// Unseen, a dot that is about to come.
        case waiting
        case coming
        /// It was there already, with another stage.
        case changed
        case leaving
    }

    /// Never `away`: while it leaves, the last one is still in it.
    var stage: TypingPill.Stage
    var step: Step
    var since = Date()
}

/// The small dark pill of voice typing: bars that move with the voice, two buttons when it listens by itself,
/// or a short note. It lies over other apps, so it looks the same in light and dark mode.
///
/// It is drawn at the bottom of a canvas that never changes, and only its outline grows and shrinks, so nothing is
/// laid out while it moves. For a sound only the bars are drawn again.
struct TypingPillView: View {
    /// Room for the widest note, and for the shadow.
    static let canvas = CGSize(width: 420, height: 80)
    /// From the bottom of the canvas to the pill.
    static let below: CGFloat = 28

    let pill: TypingPill
    let drawing: PillDrawing

    var body: some View {
        PillBody(pill: pill, look: drawing.look)
            .id(drawing.turn)
            .transition(.identity)
            .padding(.bottom, Self.below)
            .frame(width: Self.canvas.width, height: Self.canvas.height)
    }
}

private struct PillBody: View {
    let pill: TypingPill
    let look: PillLook
    @Environment(\.reducesMotion) private var reduced

    private static let height = TypingPillView.canvas.height - TypingPillView.below
    /// It comes from here and closes to its width.
    private static let dot: CGFloat = 28

    var body: some View {
        let full = look.stage.size
        let isIn = look.step == .coming || look.step == .changed
        let isDot = look.step == .waiting && !reduced
        let size = outline(of: full)
        ZStack(alignment: .bottom) {
            if look.stage.hasBars {
                PillBars(levels: pill.levels, workingSince: look.stage == .working ? look.since : nil, isPaused: look.step == .waiting)
                    .offset(y: (PillBars.size.height - full.height) / 2)
                    .transition(Motion.pillPart)
            }
            if look.stage == .locked {
                buttons
                    .frame(width: full.width, height: full.height)
                    .transition(Motion.pillPart)
            }
            if case .note(let note) = look.stage {
                PillNote(note: note) { pill.onAct(note) }
                    .frame(width: full.width, height: full.height)
                    .id(note)
                    .transition(Motion.pillPart)
            }
        }
        .frame(width: TypingPillView.canvas.width, height: Self.height, alignment: .bottom)
        .clipShape(PillShape(size: size))
        .background {
            PillShape(size: size)
                .fill(Color.pill.opacity(0.94))
                .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
        }
        .overlay {
            // Half a point, inside the edge.
            PillShape(size: size, inset: 0.25)
                .stroke(.white.opacity(0.16), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        // From the middle of the dot.
        .scaleEffect(isDot ? 0.6 : 1, anchor: UnitPoint(x: 0.5, y: 1 - Self.dot / 2 / Self.height))
        .animation(look.step == .coming ? Motion.pillIn : look.step == .changed ? Motion.pillSize : Motion.pillOut, value: look)
        .opacity(isIn ? 1 : 0)
        .animation(isIn ? Motion.pillShow : Motion.pillOut, value: isIn)
        .accessibilityElement(children: .contain)
    }

    /// With Reduce Motion it is always as big as it gets, and only fades.
    private func outline(of full: CGSize) -> CGSize {
        switch look.step {
        case .waiting where !reduced: CGSize(width: Self.dot, height: Self.dot)
        case .leaving where !reduced: CGSize(width: Self.dot, height: full.height)
        case .waiting, .coming, .changed, .leaving: full
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            PillButton(symbol: "xmark", label: tr("Cancel", "취소"), isMain: false) { pill.onCancel() }
            Spacer(minLength: 0)
            PillButton(symbol: "checkmark", label: tr("Finish", "입력하기"), isMain: true) { pill.onFinish() }
        }
        .padding(.horizontal, 5)
    }
}

/// A capsule in the middle at the bottom of what it is drawn in.
private struct PillShape: Shape {
    var size: CGSize
    /// How much smaller it is on every side.
    var inset: CGFloat = 0

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(size.width, size.height) }
        set { size = CGSize(width: newValue.first, height: newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let width = max(0, size.width - inset * 2)
        let height = max(0, size.height - inset * 2)
        return Capsule().path(in: CGRect(x: rect.midX - width / 2, y: rect.maxY - inset - height, width: width, height: height))
    }
}

/// Nine bars as high as what was just heard. Without a sound they are dots that lie still: that they move says
/// "I hear you", so nothing else ever moves them while it listens.
private struct PillBars: View {
    static let size = CGSize(width: 43, height: tallest)

    let levels: TypingLevels
    /// Since when the last words are being made into text; nil while it listens.
    let workingSince: Date?
    let isPaused: Bool
    @Environment(\.reducesMotion) private var reduced

    private static let weights = [0.35, 0.55, 0.8, 0.95, 1, 0.95, 0.8, 0.55, 0.35]
    /// Of a bar, and between two.
    private static let width = 2.5
    /// How high a bar is as a dot, at the crest of the wave, and at its loudest.
    private static let flat = 3.0
    private static let crest = 6.0
    private static let tallest = 16.0

    private struct Bar {
        var frame: CGRect
        var strength: Double
    }

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { timeline in
            let bars = drawn(at: timeline.date)
            // Sendable, since it is up to SwiftUI on which thread it draws.
            Canvas { @Sendable context, _ in
                for bar in bars {
                    context.fill(Capsule().path(in: bar.frame), with: .color(.white.opacity(bar.strength)))
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    private func drawn(at now: Date) -> [Bar] {
        let level = Double(levels.advance(to: now))
        let rounds = workingSince.map { max(0, now.timeIntervalSince($0)) / Motion.waitingSeconds }
        return Self.weights.enumerated().map { index, weight in
            // Each sways a little on its own, by as much as there is to hear.
            let sway: Double = reduced ? 0 : sin(now.timeIntervalSinceReferenceDate * 11 + Double(index) * 2.1)
            let loudness = min(1, level * weight * (1 + 0.18 * sway))
            var height = Self.flat + (Self.tallest - Self.flat) * loudness
            var strength = 1.0
            if let rounds, reduced {
                // All of them together and slowly: down in one round, up in the next.
                strength = Self.strength(0.5 + 0.5 * cos(rounds * .pi))
            } else if let rounds {
                // What was heard last sinks while the wave comes up, in a sixth of its first round.
                let share = min(1, rounds * 6)
                let wave = Self.wave(at: Double(index) / Double(Self.weights.count - 1), rounds: rounds)
                height = max(height, Self.flat + (Self.crest - Self.flat) * wave * share)
                strength = 1 - share + share * Self.strength(wave)
            }
            let x = Double(index) * Self.width * 2
            return Bar(frame: CGRect(x: x, y: (Self.tallest - height) / 2, width: Self.width, height: height), strength: strength)
        }
    }

    /// From 35 % to full.
    private static func strength(_ wave: Double) -> Double {
        0.35 + 0.65 * wave
    }

    /// How much of the wave is at `place`, 0 the first bar and 1 the last. It comes in from the left and has gone
    /// out at the right before the next one comes.
    private static func wave(at place: Double, rounds: Double) -> Double {
        let half = 0.35
        let middle = rounds.truncatingRemainder(dividingBy: 1) * (1 + 2 * half) - half
        let distance = abs(place - middle) / half
        return distance < 1 ? 0.5 + 0.5 * cos(distance * .pi) : 0
    }
}

/// ✕ and ✓, for when the key isn't held.
private struct PillButton: View {
    let symbol: String
    let label: String
    /// The white one.
    let isMain: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let strength = isMain ? (hovering ? 0.88 : 1) : PillNote.fill(hovering)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(isMain ? Color.pill : .white)
                .frame(width: 22, height: 22)
                .background(.white.opacity(strength), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.pressableIcon)
        .tracksHover($hovering)
        .accessibilityLabel(label)
    }
}

/// Why nothing was typed, and what can be done about it.
private struct PillNote: View {
    let note: TypingPill.Note
    let act: () -> Void
    @State private var hovering = false

    private static let edge: CGFloat = 14
    private static let gap: CGFloat = 10
    /// Beside the button's title, and from the button to the pill's edge.
    private static let buttonInset: CGFloat = 10
    private static let buttonEdge: CGFloat = 5

    var body: some View {
        HStack(spacing: 0) {
            Text(note.text)
                .textRole(.secondary)
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize()
            if let title = note.action {
                Spacer(minLength: Self.gap)
                Button(action: act) {
                    Text(title)
                        .font(.system(size: TextRole.secondary.size, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, Self.buttonInset)
                        .frame(height: 22)
                        .background(.white.opacity(Self.fill(hovering)), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .tracksHover($hovering)
            }
        }
        .padding(.leading, Self.edge)
        .padding(.trailing, note.action == nil ? Self.edge : Self.buttonEdge)
    }

    /// Behind a button that isn't white.
    static func fill(_ hovering: Bool) -> Double {
        hovering ? 0.24 : 0.14
    }

    /// Measured, so the pill knows its size before it is drawn. An even number: in the middle of the canvas its
    /// text is on whole points then.
    static func width(of note: TypingPill.Note) -> CGFloat {
        var points = edge + measured(note.text, .regular)
        if let title = note.action {
            points += gap + buttonInset + measured(title, .medium) + buttonInset + buttonEdge
        } else {
            points += edge
        }
        return 2 * (points / 2).rounded(.up)
    }

    private static func measured(_ text: String, _ weight: NSFont.Weight) -> CGFloat {
        let font = NSFont.systemFont(ofSize: TextRole.secondary.size, weight: weight)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

extension TypingPill.Stage {
    /// How big the pill is.
    @MainActor var size: CGSize {
        switch self {
        case .away, .listening, .working: CGSize(width: 68, height: 28)
        case .locked: CGSize(width: 128, height: 32)
        case .note(let note): CGSize(width: PillNote.width(of: note), height: 32)
        }
    }

    fileprivate var hasBars: Bool {
        switch self {
        case .listening, .locked, .working: true
        case .away, .note: false
        }
    }

    /// Whether there is anything to click.
    @MainActor var hasButtons: Bool {
        switch self {
        case .locked: true
        case .note(let note): note.action != nil
        case .away, .listening, .working: false
        }
    }

    /// What VoiceOver says when it comes. The work is over in a moment, and that it is, the text itself tells.
    @MainActor var spoken: String? {
        switch self {
        case .listening: tr("Listening", "듣고 있어요")
        case .locked: tr("Listening until you press the key again", "키를 다시 누를 때까지 듣고 있어요")
        case .note(let note): note.text
        case .away, .working: nil
        }
    }
}

extension TypingPill.Note {
    @MainActor var text: String {
        switch self {
        case .copied: tr("No text field here. Press ⌘V to paste", "입력할 칸이 없어서 복사해 뒀어요. ⌘V로 붙여 넣으세요")
        case .silent: tr("No sound from the microphone", "마이크에서 소리가 들리지 않아요")
        case .failed: tr("Couldn't transcribe that", "변환하지 못했어요")
        case .needsMicrophone: tr("Tact needs your microphone", "마이크 권한이 필요해요")
        case .needsModel: tr("Download a transcription model first", "텍스트 변환 모델을 먼저 다운로드해 주세요")
        case .preparing: tr("Preparing the model. This happens once", "모델을 준비하고 있어요. 처음 한 번만 걸려요")
        }
    }

    /// The button of it; nil where there is nothing to do.
    @MainActor var action: String? {
        switch self {
        case .failed: tr("Try again", "다시 시도")
        case .needsMicrophone: tr("Allow…", "허용…")
        case .needsModel: tr("Open", "열기")
        case .copied, .silent, .preparing: nil
        }
    }
}

extension Color {
    /// The pill, and what is dark on its white button.
    fileprivate static let pill = Color(.sRGB, red: 17 / 255, green: 17 / 255, blue: 19 / 255)
}
