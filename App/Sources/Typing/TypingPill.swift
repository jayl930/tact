import Foundation
import Observation

/// What voice typing shows right now, for its view. `VoiceTypingController` sets it.
@MainActor
@Observable
final class TypingPill {
    enum Stage: Equatable {
        /// Nothing is on the screen.
        case away
        /// The key is held down.
        case listening
        /// Listening without the key, with buttons to cancel and to finish.
        case locked
        /// The last words are being made into text.
        case working
        case note(Note)
    }

    /// Why no text went in. It goes by itself after a moment.
    enum Note: Equatable {
        /// No text field took it, so it is on the clipboard.
        case copied
        /// The microphone gave no sound at all.
        case silent
        /// Transcribing failed. What was said is kept for another try.
        case failed
        case needsMicrophone
        case needsModel
        /// The model is being prepared for this Mac, which happens once.
        case preparing
    }

    var stage = Stage.away
    /// Loudness, 0 to 1, for each 20 ms of what was just heard. Drawn frame by frame, so it is not observed.
    @ObservationIgnored let levels = TypingLevels()

    /// The buttons of the pill and its notes.
    @ObservationIgnored var onCancel: () -> Void = {}
    @ObservationIgnored var onFinish: () -> Void = {}
    /// Try again, or open what the note asks for.
    @ObservationIgnored var onAct: (Note) -> Void = { _ in }
}

/// Sound arrives in lumps of about 100 ms. The bars play it back evenly, a lump behind.
@MainActor
final class TypingLevels {
    /// The sound one level stands for, in seconds.
    private static let step = 0.02
    /// A fifth of a second: no more waits, and no more is made up for at once.
    private static let most = 10

    private var waiting: [Float] = []
    /// Up to where it was played.
    private var last: Date?
    /// Loudness there and one step earlier, rising fast and falling slowly, like a voice.
    private var level: Float = 0
    private var before: Float = 0

    func add(_ new: [Float]) {
        waiting += new
        if waiting.count > Self.most {
            waiting.removeFirst(waiting.count - Self.most)
        }
    }

    func reset() {
        waiting = []
        last = nil
        level = 0
        before = 0
    }

    /// Moves on to `now` and returns the loudness there, between two steps as well: a screen draws more often
    /// than there are levels.
    func advance(to now: Date) -> Float {
        // The Mac's clock can be set back.
        guard let last, now >= last else {
            self.last = now
            return level
        }
        let passed = now.timeIntervalSince(last) / Self.step
        guard passed < Double(Self.most) else {
            play(Self.most)
            before = level
            self.last = now
            return level
        }
        let steps = Int(passed)
        play(steps)
        self.last = last.addingTimeInterval(Double(steps) * Self.step)
        return before + (level - before) * Float(passed - Double(steps))
    }

    private func play(_ steps: Int) {
        for _ in 0..<steps {
            let goal = waiting.isEmpty ? 0 : waiting.removeFirst()
            before = level
            level += (goal - level) * (goal > level ? 0.55 : 0.18)
        }
    }
}
