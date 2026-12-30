@preconcurrency import AVFoundation
import os
import TactAudioObjC

/// What a `TrackPlayer` needs of the audio graph. The player asks and goes on, so the main actor never
/// waits here. A protocol, so that tests can put in a deck of their own, which needs no sound output.
///
/// The functions are on the main actor one by one, and not the protocol as a whole. Otherwise `AudioDeck`
/// would be on the main actor with everything it has, and its state belongs to its queue.
protocol PlaybackDeck: AnyObject, Sendable {
    /// Takes the tracks that are played together. `changed` is called when the output device went away
    /// under the engine, which has stopped by itself then.
    @MainActor func open(_ tracks: OpenedTracks, rate: Float, changed: @escaping @MainActor @Sendable () -> Void)
    /// Stops and lets go of the tracks.
    @MainActor func close()
    /// Plays every track from `seconds`. `started` is told once the sound is about to start, or gets nil
    /// when it can't. Not called at all when another `play`, `stop` or `close` was asked for in the meantime.
    @MainActor func play(from seconds: Double, started: @escaping @MainActor @Sendable (PlayingSound?) -> Void)
    /// The same with only these stretches, one after another. The seconds played leave out what is between them.
    @MainActor func play(_ stretches: PlayStretches, started: @escaping @MainActor @Sendable (PlayingSound?) -> Void)
    @MainActor func stop()
    @MainActor func setRate(_ rate: Float)
}

/// A recording's tracks, open for reading. Safe to hand over: whoever opened the files is done with them,
/// and from then on only the deck's queue uses them.
struct OpenedTracks: @unchecked Sendable {
    var files: [AVAudioFile]
    /// Of the longest track, in seconds.
    var duration: Double
}

/// A sound that is about to start, or has started.
struct PlayingSound: Sendable {
    /// When its first moment plays.
    let start: ContinuousClock.Instant
    /// The seconds played since then by the nodes' own clock, or nil while that can't be told.
    let played: @Sendable () -> Double?
}

/// The audio graph behind a `TrackPlayer`: a node for every track, all into one mixer, then the speed, then
/// the output. With the Mac's own speakers, making the first one after a launch takes 35 to 55 ms, starting
/// the output device 30 to 50, and stopping it up to 13. So the graph is only touched on a queue of its own,
/// in the order things were asked for.
final class AudioDeck: PlaybackDeck, @unchecked Sendable {
    /// One for all decks: the recording that is left has stopped before the next one starts.
    private static let queue = DispatchQueue(label: "Kryptic.Tact.playback", qos: .userInitiated)

    /// The number of the last `play`, `stop` or `close`. Each takes the next number when it is asked for, and
    /// a `play` or `stop` that is no longer the last when its turn comes is left out. An arrow key held down
    /// asks for thirty places a second, and only the last of them is worth starting. And a pause pressed
    /// while the device starts must not be followed by sound.
    private let lastRequest = OSAllocatedUnfairLock(initialState: 0)

    /// Made by the first `open` and kept for the next one. Not made in `init`: SwiftUI may make a player, and
    /// a deck with it, every time a view is rebuilt. Only touched on `queue`, like all below.
    private var graph: PlaybackGraph?
    private var tracks: [(file: AVAudioFile, node: AVAudioPlayerNode)] = []
    /// What hands over the stretches that play, and the files it reads, opened when first needed. They are
    /// opened on `queue` too, so they always belong to the open tracks.
    private var feed: StretchFeed?
    private var feedTracks: [StretchFeed.Track] = []
    private var observer: (any NSObjectProtocol)?

    /// - Parameter graph: One of a test's own, which renders into memory.
    init(graph: PlaybackGraph? = nil) {
        self.graph = graph
    }

    /// Whatever is asked for holds the deck until it is done, so the queue no longer uses what is read here.
    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        // It may still play. Stopping waits for the device, and the deck may be let go of on the main actor.
        if let graph {
            Self.queue.async { graph.engine.stop() }
        }
    }

    @MainActor func open(_ tracks: OpenedTracks, rate: Float, changed: @escaping @MainActor @Sendable () -> Void) {
        Self.queue.async { [self] in
            let graph = self.graph ?? PlaybackGraph()
            self.graph = graph
            graph.setRate(rate)
            for file in tracks.files {
                let node = AVAudioPlayerNode()
                graph.engine.attach(node)
                graph.engine.connect(node, to: graph.mixer, format: file.processingFormat)
                self.tracks.append((file, node))
            }
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: graph.engine,
                queue: nil
            ) { _ in
                // Called on a queue of the engine's own, where letting go of the engine can hang. So this
                // holds on to neither the engine nor the deck, and only passes the news on.
                Task { @MainActor in changed() }
            }
        }
    }

    @MainActor func close() {
        takeNumber()
        Self.queue.async { [self] in
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
            halt()
            for track in tracks {
                graph?.engine.detach(track.node)
            }
            tracks = []
            feedTracks = []
        }
    }

    @MainActor func play(from seconds: Double, started: @escaping @MainActor @Sendable (PlayingSound?) -> Void) {
        play(started: started, start: { deck, _ in deck.start(from: seconds) })
    }

    @MainActor func play(_ stretches: PlayStretches, started: @escaping @MainActor @Sendable (PlayingSound?) -> Void) {
        play(started: started, opening: { $0.openFeedTracks() }, start: { deck, request in deck.start(stretches, in: request) })
    }

    /// What `opening` does goes on under the sound before, which plays until everything is there for the next.
    @MainActor private func play(started: @escaping @MainActor @Sendable (PlayingSound?) -> Void,
                                 opening: @escaping @Sendable (AudioDeck) -> Void = { _ in },
                                 start: @escaping @Sendable (AudioDeck, _ request: Int) -> PlayingSound?) {
        let request = takeNumber()
        Self.queue.async { [self] in
            guard isLast(request) else {
                return
            }
            opening(self)
            let ready = makeReady()
            // Looked at again: a pause or another place may have been asked for while the device started.
            guard isLast(request) else {
                return
            }
            let sound = ready ? start(self, request) : nil
            Task { @MainActor in started(sound) }
        }
    }

    @MainActor func stop() {
        let request = takeNumber()
        Self.queue.async { [self] in
            guard isLast(request) else {
                return
            }
            halt()
        }
    }

    /// Before the first `open` there is no graph, and nothing to do: the speed comes with the tracks.
    @MainActor func setRate(_ rate: Float) {
        Self.queue.async { [self] in graph?.setRate(rate) }
    }

    @discardableResult
    @MainActor private func takeNumber() -> Int {
        lastRequest.withLock { number in
            number += 1
            return number
        }
    }

    private func isLast(_ request: Int) -> Bool {
        lastRequest.withLock { $0 == request }
    }

    // MARK: On the queue

    /// Stops what plays and has the engine ready for another sound. False when it can't start, or when
    /// nothing is open.
    private func makeReady() -> Bool {
        guard let graph, !tracks.isEmpty else {
            return false
        }
        feed = nil
        for track in tracks {
            track.node.stop()
        }
        return graph.startAnew()
    }

    /// Starts every track that has something left at `seconds`. All start at one moment that is a little
    /// ahead, which keeps them in step. Nil when one can't start or none has anything left: then none plays.
    private func start(from seconds: Double) -> PlayingSound? {
        var nodes: [AVAudioPlayerNode] = []
        for track in tracks {
            let first = AVAudioFramePosition(seconds * track.file.processingFormat.sampleRate)
            let count = track.file.length - first
            guard count > 0 else {
                continue
            }
            // The count has 32 bits, which is a day at 48 kHz.
            track.node.scheduleSegment(track.file, startingFrame: first, frameCount: AVAudioFrameCount(clamping: count), at: nil)
            nodes.append(track.node)
        }
        return start(nodes)
    }

    /// Opens the files the stretches are read from, once for the open tracks. Asking for the length is what
    /// takes long, 12 ms for three hours: a recording's file has to be gone through for it.
    private func openFeedTracks() {
        guard feedTracks.isEmpty else {
            return
        }
        feedTracks = tracks.map { track in
            let file = (try? AVAudioFile(forReading: track.file.url)) ?? track.file
            _ = file.length
            return StretchFeed.Track(file: file, node: track.node)
        }
    }

    /// Starts every track with these stretches. The first second is ready before that, the rest follows.
    private func start(_ stretches: PlayStretches, in request: Int) -> PlayingSound? {
        // Held weakly: the nodes keep this, and the deck keeps the nodes.
        let feed = StretchFeed(tracks: feedTracks, stretches: stretches) { [weak self] end in
            Self.queue.async { [weak self] in self?.goOn(after: end, in: request) }
        }
        self.feed = feed
        feed.fill(upTo: 1)
        let sound = start(feedTracks.map(\.node))
        if sound != nil {
            Self.queue.async { [weak self] in self?.goOn(after: 0, in: request) }
        }
        return sound
    }

    /// Keeps 10 seconds handed over beyond what the nodes have taken, at double speed 5 seconds of time.
    private func goOn(after seconds: Double, in request: Int) {
        if isLast(request) {
            feed?.fill(upTo: seconds + 10)
        }
    }

    /// Starts the nodes together.
    private func start(_ nodes: [AVAudioPlayerNode]) -> PlayingSound? {
        // The same moment on two clocks: the nodes go by the first, and what is drawn goes by the second.
        let ahead = 0.05
        let time = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: ahead))
        let start = ContinuousClock.now.advanced(by: .seconds(ahead))
        guard !nodes.isEmpty, nodes.allSatisfy({ startNode($0, at: time) }) else {
            halt()
            return nil
        }
        let playing = PlayingNodes(nodes: nodes)
        return PlayingSound(start: start, played: { playing.played() })
    }

    /// The engine stops as well as the nodes: one that runs keeps the output device on.
    private func halt() {
        feed = nil
        for track in tracks {
            track.node.stop()
        }
        graph?.engine.stop()
    }
}

/// What every recording is played through. Safe to hand over, because only the deck's queue uses it.
struct PlaybackGraph: @unchecked Sendable {
    let engine = AVAudioEngine()
    let mixer = AVAudioMixerNode()
    let speed = AVAudioUnitTimePitch()

    init() {
        engine.attach(mixer)
        engine.attach(speed)
        engine.connect(mixer, to: speed, format: nil)
        engine.connect(speed, to: engine.mainMixerNode, format: nil)
    }

    func setRate(_ rate: Float) {
        speed.rate = rate
        // Changing the speed without the pitch takes work even when there is nothing to change.
        speed.bypass = rate == 1
    }

    /// Starts the engine with nothing left in it of a sound before. False when it can't start.
    ///
    /// Also when it runs, for a seek, although the device then starts again. A mixer brings what it is given
    /// to its own sample rate and keeps the last samples of that. In an engine that goes on running they come
    /// out just before the next sound, as a tick, and no `reset` takes them out, only a stop.
    func startAnew() -> Bool {
        engine.stop()
        return (try? engine.start()) != nil
    }
}

/// The nodes of one sound, for telling how far it is. Safe to hand over, because the main actor only reads
/// their clock. The queue may hand them more stretches at the same time, which a node allows, and it stops them
/// only after the player has asked for something else and let go of this.
private struct PlayingNodes: @unchecked Sendable {
    let nodes: [AVAudioPlayerNode]

    func played() -> Double? {
        nodes.compactMap { node -> Double? in
            // Until the first render the time has nothing to say.
            guard let now = node.lastRenderTime, now.isSampleTimeValid, let time = node.playerTime(forNodeTime: now) else {
                return nil
            }
            return Double(time.sampleTime) / time.sampleRate
        }.max()
    }
}
