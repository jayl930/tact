import AVFoundation
import Foundation
import Observation

/// Plays back a recording: its tracks together, from any point, at any speed.
/// It reads the tracks the way the engine did, so a transcript's times land where they should.
///
/// The audio graph is not here but in an `AudioDeck`, on a queue of its own. Starting the output device and
/// the nodes takes 40 to 70 ms with the Mac's own speakers, and on the main actor nothing on screen could
/// move in that time, not even the Play button. So what views read changes at once, and the sound follows
/// when the device is ready.
@MainActor
@Observable
public final class TrackPlayer {
    /// True from the press on, a moment before there is sound.
    public private(set) var isPlaying = false
    /// Seconds from the start. While playing it changes once a second, and at once on a seek, so a view that
    /// shows it isn't drawn 20 times a second; `position(at:)` is exact, and `follow` tells every step.
    public private(set) var position: Double = 0 {
        didSet { place = position }
    }
    /// Zero until `load` has opened a track.
    public private(set) var duration: Double = 0
    public private(set) var rate: Float = 1

    private let deck: any PlaybackDeck
    /// What plays. Nil until the deck has said that it is about to start.
    @ObservationIgnored private var sound: PlayingSound?
    /// Counted up whenever the sound is let go of, so that an answer that is too late is known by its number.
    @ObservationIgnored private var round = 0
    /// Where playback was last read to be.
    @ObservationIgnored private var place: Double = 0 {
        didSet {
            for follower in followers.values {
                follower(place)
            }
        }
    }
    @ObservationIgnored private var followers: [String: (Double) -> Void] = [:]
    /// The only places that play, as they were asked for, and as far as the open tracks have them.
    @ObservationIgnored private var only: [ClosedRange<Double>]?
    @ObservationIgnored private var stretches: PlayStretches?
    /// What plays since the nodes' own clocks started: from there to the end, or what is left of `stretches`.
    @ObservationIgnored private var course: PlayStretches?
    /// Seconds of time the sound goes on after `course` has ended. The nodes' clock is ahead of what is heard,
    /// and the last stretch ends with a syllable, which stopping at once would cut. Silence is all that follows.
    @ObservationIgnored private var tail: Double = 0
    /// A straight line through playback for views drawn on every frame: the seconds played at `anchorAt`.
    /// The nodes' clock moves in render-sized jumps, so it is only re-anchored when it drifts away.
    @ObservationIgnored private var anchor: Double = 0
    /// Nil until the sound starts. The line stands still until then, or the bar would run ahead of the sound.
    @ObservationIgnored private var anchorAt: ContinuousClock.Instant?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    /// Cheap: SwiftUI may make a player every time a view is rebuilt. The audio graph, which
    /// reaches the output device, is only set up once `load` has opened a track.
    public convenience init() {
        self.init(deck: AudioDeck())
    }

    init(deck: any PlaybackDeck) {
        self.deck = deck
    }

    /// Calls `follower` with the place now, then 20 times a second while playing and whenever it is moved.
    /// Outside SwiftUI's sight, so what follows closely draws only when what it shows changes. One per name.
    public func follow(_ name: String, _ follower: @escaping (Double) -> Void) {
        followers[name] = follower
        follower(place)
    }

    public func unfollow(_ name: String) {
        followers[name] = nil
    }

    /// Opens the tracks off the main thread; finding the length of a long one takes a moment.
    /// Tracks that can't be read are left out.
    public func load(_ urls: [URL]) async {
        unload()
        let opened = await Task.detached(priority: .userInitiated) {
            let files = urls.compactMap { try? AVAudioFile(forReading: $0) }.filter { $0.length > 0 }
            let duration = files.map { Double($0.length) / $0.processingFormat.sampleRate }.max() ?? 0
            return OpenedTracks(files: files, duration: duration)
        }.value
        guard !Task.isCancelled, !opened.files.isEmpty else {
            return
        }
        // Headphones unplugged, or another output picked: the engine has stopped, so say so.
        deck.open(opened, rate: rate) { [weak self] in self?.pause() }
        duration = opened.duration
        stretches = only.flatMap { PlayStretches($0, duration: duration) }
    }

    /// Stops and lets go of the files.
    public func unload() {
        halt()
        deck.close()
        position = 0
        duration = 0
        stretches = nil
    }

    /// Plays only these places from now on, one after another, or everything again with nil. They are in
    /// order and apart from each other. While it plays it goes on with the next of them, and pauses where it
    /// is when there is none after it. Paused, it stays where it is until the next `play`. When the
    /// recording has none of the places, everything plays: a Play that does nothing would look broken.
    public func playOnly(_ places: [ClosedRange<Double>]?) {
        guard places != only else {
            return
        }
        let now = position(at: .now)
        only = places
        stretches = places.flatMap { PlayStretches($0, duration: duration) }
        guard isPlaying else {
            return
        }
        if let stretches, stretches.next(from: now) == nil {
            pause()
        } else {
            play(from: now)
        }
    }

    /// From where it is, or from the start when it stands at the end.
    public func play() {
        play(from: position < (stretches?.end ?? duration) ? position : 0)
    }

    /// With only some places to play, from the next of them.
    public func play(from seconds: Double) {
        guard duration > 0 else {
            return
        }
        let seconds = stretches?.landing(at: seconds) ?? seconds
        guard seconds < duration, let course = (stretches ?? PlayStretches([0...duration], duration: duration))?.rest(from: seconds) else {
            // Nothing is left to play there.
            finish()
            return
        }
        letGo()
        position = max(0, seconds)
        self.course = course
        tail = stretches == nil ? 0 : 0.25
        // Nothing should move before the sound does, and only the deck can say when that is.
        anchor = 0
        anchorAt = nil
        // On a seek it stays true all the way, and what shows it isn't drawn again.
        if !isPlaying {
            isPlaying = true
        }
        let round = self.round
        let started: @MainActor @Sendable (PlayingSound?) -> Void = { [weak self] sound in
            self?.started(sound, in: round)
        }
        if stretches == nil {
            deck.play(from: position, started: started)
        } else {
            deck.play(course, started: started)
        }
    }

    /// The deck's answer to a `play`: the sound that is about to start, or nil when it can't.
    private func started(_ sound: PlayingSound?, in round: Int) {
        // The deck leaves out what is outdated, but an answer may have been on its way here already.
        guard round == self.round else {
            return
        }
        guard let sound else {
            isPlaying = false
            return
        }
        self.sound = sound
        anchorAt = sound.start
        ticker = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.tick()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Where playback is now, for something drawn on every frame: it moves at an even speed between
    /// the 50 ms reads, so it glides instead of stepping.
    public func position(at now: ContinuousClock.Instant) -> Double {
        guard isPlaying, let course else {
            return position
        }
        return course.place(after: line(at: now))
    }

    /// The seconds played by then.
    private func line(at now: ContinuousClock.Instant) -> Double {
        guard let anchorAt else {
            return anchor
        }
        let since = now - anchorAt
        let seconds = Double(since.components.seconds) + Double(since.components.attoseconds) / 1e18
        return anchor + max(0, seconds) * Double(rate)
    }

    public func pause() {
        tick()
        halt()
        if position != place {
            position = place
        }
    }

    public func seek(to seconds: Double) {
        if isPlaying {
            play(from: seconds)
        } else {
            position = stretches?.landing(at: seconds) ?? min(max(0, seconds), duration)
        }
    }

    /// Goes some seconds on, or back when negative. With only some places to play, these are seconds of
    /// theirs: going back from the start of one leads into the one before it, never to the same start again.
    public func skip(by seconds: Double) {
        let now = position(at: .now)
        guard let stretches else {
            seek(to: min(max(0, now + seconds), duration))
            return
        }
        let played = stretches.played(until: now) + seconds
        if played < stretches.total {
            seek(to: stretches.place(after: max(0, played)))
        } else if isPlaying {
            finish()
        } else {
            position = stretches.end
        }
    }

    public func setRate(_ rate: Float) {
        // The line goes on from where it is. One that waits for the sound keeps waiting.
        if isPlaying, let anchorAt {
            let now = ContinuousClock.now
            anchor = line(at: now)
            self.anchorAt = max(now, anchorAt)
        }
        self.rate = rate
        deck.setRate(rate)
    }

    private func halt() {
        letGo()
        isPlaying = false
        deck.stop()
    }

    /// Lets go of what plays, and of an answer that is still to come.
    private func letGo() {
        ticker?.cancel()
        ticker = nil
        sound = nil
        round += 1
    }

    /// Stops and goes back to the start.
    private func finish() {
        halt()
        position = 0
    }

    /// Reads where playback is. At the end, and after the `tail`, it stops and goes back to the start.
    private func tick() {
        guard isPlaying, let course, let played = sound?.played().map({ max(0, $0) }) else {
            return
        }
        place = course.place(after: played)
        let now = ContinuousClock.now
        if abs(line(at: now) - played) > 0.08 * Double(rate) {
            anchor = played
            anchorAt = now
        }
        if place >= course.end, tail == 0 || played >= course.total + tail * Double(rate) {
            finish()
        } else if Int(place) != Int(position) {
            position = place
        }
    }
}
