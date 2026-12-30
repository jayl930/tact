import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// Where playback is in the transcript. The word moves several times a second: a view that asks only for
/// the line isn't drawn again for it, and the page around the text asks for neither.
@MainActor
@Observable
final class TranscriptCursor {
    /// Nil until something was played.
    private(set) var line: Int?
    /// Position of the word within the line.
    private(set) var word = 0

    func move(to line: Int?, word: Int = 0) {
        if self.line != line {
            self.line = line
        }
        if self.word != word {
            self.word = word
        }
    }
}

/// Turns the playing time into a line and word.
struct CursorTracker: View {
    let player: TrackPlayer
    let segments: [Segment]
    let language: String
    let cursor: TranscriptCursor
    /// The speaker who is shown alone: over their lines, nobody else's is the one being said.
    var alone: SpeakerGroup?

    private struct Key: Equatable {
        var segments: [Segment]
        var alone: SpeakerGroup?
    }

    var body: some View {
        Color.clear
            .onChange(of: Key(segments: segments, alone: alone), initial: true) {
                player.follow("cursor") { [segments, language, cursor, alone] now in
                    let said = alone.map { Transcript.line(at: now, of: $0, in: segments) } ?? Transcript.line(at: now, in: segments)
                    guard now > 0, let line = said else {
                        cursor.move(to: nil)
                        return
                    }
                    let words = Transcript.words(of: segments[line], language: language)
                    cursor.move(to: line, word: words.lastIndex { $0.start <= now } ?? 0)
                }
            }
            .onDisappear { player.unfollow("cursor") }
    }
}

/// Whether a transcript's text keeps the line being played in sight. The page turns it on when the
/// user plays, seeks or clicks a sentence, and the text turns it off when the user moves it.
@MainActor
@Observable
final class TextFollowing {
    @ObservationIgnored var on = true
    /// A sentence that was clicked is in view already, so the text stays where it is for it.
    @ObservationIgnored var clicked: Int?
    /// Counted up to have the line being played brought into view now, not only when the next one starts.
    private(set) var returns = 0

    func comeBack() {
        on = true
        returns += 1
    }
}

/// Tells when playback starts. A view of its own, so that the page around it isn't made again at Play and
/// Pause, and every paragraph with it.
struct PlayTracker: View {
    let player: TrackPlayer
    let started: () -> Void

    var body: some View {
        Color.clear.onChange(of: player.isPlaying) { _, now in
            if now {
                started()
            }
        }
    }
}

/// Tells when playback gets to another line, without drawing the text again for it.
struct LineTracker: View {
    let cursor: TranscriptCursor
    let moved: (Int?) -> Void

    var body: some View {
        Color.clear.onChange(of: cursor.line) { _, line in moved(line) }
    }
}
