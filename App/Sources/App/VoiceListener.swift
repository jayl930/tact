import AVFoundation
import Foundation
import Observation

/// Plays one part of someone's voice, to hear who it is: in the panel over a note, on its page for picking
/// segments and on People's. There is one for all of them, so only one part plays at a time.
@MainActor
@Observable
final class VoiceListener {
    /// What plays: a part of a voice, and the page or the note it was started from.
    struct Place: Hashable {
        let owner: UUID
        let voice: Int
        let part: Int
    }

    private(set) var playing: Place?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ending: Task<Void, Never>?

    /// Plays seconds of a file from start to end. Pressing it again, or another part, stops it.
    func toggle(_ place: Place, in path: String, from start: Double, for seconds: Double) {
        let wasPlaying = playing == place
        stop()
        guard !wasPlaying else {
            return
        }
        // Shown at once. The sound follows when the output device is ready.
        playing = place
        let file = URL(fileURLWithPath: path)
        ending = Task { [weak self] in
            let starting = Task.detached(priority: .userInitiated) { Self.sound(of: file, from: start) }
            // A stop, or another part picked, reaches it while it starts.
            let sound = await withTaskCancellationHandler {
                await starting.value
            } onCancel: {
                starting.cancel()
            }
            guard !Task.isCancelled else {
                sound?.player.stop()
                return
            }
            if let sound {
                self?.player = sound.player
                try? await Task.sleep(for: .seconds(seconds))
            }
            guard !Task.isCancelled else {
                return
            }
            self?.stop()
        }
    }

    func stop() {
        ending?.cancel()
        ending = nil
        player?.stop()
        player = nil
        // Set only when it changes: pages that show it would be drawn again for nothing.
        if playing != nil {
            playing = nil
        }
    }

    /// A player that plays. Safe to hand over: whoever started it is done with it, and from then on only the
    /// main actor uses it.
    private struct Sound: @unchecked Sendable {
        let player: AVAudioPlayer
    }

    /// Starts a file at a place in it. Called away from the main actor: the output device takes a moment to
    /// start, and nothing on screen would move in that time. Nil when nothing plays: the file can't be read,
    /// the device doesn't start, or the task was cancelled in the meantime.
    private nonisolated static func sound(of file: URL, from start: Double) -> Sound? {
        guard let player = try? AVAudioPlayer(contentsOf: file), !Task.isCancelled else {
            return nil
        }
        player.currentTime = start
        guard player.play(), !Task.isCancelled else {
            player.stop()
            return nil
        }
        return Sound(player: player)
    }
}
