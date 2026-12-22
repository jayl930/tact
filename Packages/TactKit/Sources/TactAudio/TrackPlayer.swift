@preconcurrency import AVFoundation
import Foundation
import Observation

/// Plays back a recording: its tracks together, from any point, at any speed.
/// It reads the tracks the way the engine did, so a transcript's times land where they should.
@MainActor
@Observable
public final class TrackPlayer {
    public private(set) var isPlaying = false
    /// Seconds from the start. While playing it changes once a second, and at once on a seek, so a view that
    /// shows it isn't drawn 20 times a second; `position(at:)` is exact, and `follow` tells every step.
    public private(set) var position: Double = 0 {
        didSet { place = position }
    }
    /// Zero until `load` has opened a track.
    public private(set) var duration: Double = 0
    public private(set) var rate: Float = 1

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let mixer = AVAudioMixerNode()
    @ObservationIgnored private let speed = AVAudioUnitTimePitch()
    @ObservationIgnored private var tracks: [(file: AVAudioFile, node: AVAudioPlayerNode)] = []
    /// Where playback was last read to be.
    @ObservationIgnored private var place: Double = 0 {
        didSet {
            for follower in followers.values {
                follower(place)
            }
        }
    }
    @ObservationIgnored private var followers: [String: (Double) -> Void] = [:]
    /// Where the nodes' own clocks started.
    @ObservationIgnored private var origin: Double = 0
    /// A straight line through playback for views drawn on every frame: the place at `anchorAt`. The
    /// nodes' clock moves in render-sized jumps, so it is only re-anchored when it drifts away.
    @ObservationIgnored private var anchor: Double = 0
    @ObservationIgnored private var anchorAt = ContinuousClock.now
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var outputChanges: Task<Void, Never>?
    @ObservationIgnored private var wired = false

    /// Cheap: SwiftUI may make a player every time a view is rebuilt. The audio graph, which
    /// reaches the output device, is only set up by the first `load`.
    public init() {}

    private func wire() {
        guard !wired else {
            return
        }
        wired = true
        engine.attach(mixer)
        engine.attach(speed)
        engine.connect(mixer, to: speed, format: nil)
        engine.connect(speed, to: engine.mainMixerNode, format: nil)
        speed.bypass = rate == 1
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

    private struct Opened: @unchecked Sendable {
        var files: [AVAudioFile]
        var duration: Double
    }

    /// Opens the tracks off the main thread; finding the length of a long one takes a moment.
    /// Tracks that can't be read are left out.
    public func load(_ urls: [URL]) async {
        wire()
        unload()
        let opened = await Task.detached(priority: .userInitiated) {
            let files = urls.compactMap { try? AVAudioFile(forReading: $0) }.filter { $0.length > 0 }
            let duration = files.map { Double($0.length) / $0.processingFormat.sampleRate }.max() ?? 0
            return Opened(files: files, duration: duration)
        }.value
        guard !Task.isCancelled, !opened.files.isEmpty else {
            return
        }
        for file in opened.files {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: mixer, format: file.processingFormat)
            tracks.append((file, node))
        }
        duration = opened.duration
        // Headphones unplugged, or another output picked: the engine has stopped, so say so.
        let changes = NotificationCenter.default.notifications(named: .AVAudioEngineConfigurationChange, object: engine)
            .map { _ in () }
        outputChanges = Task { [weak self] in
            for await _ in changes {
                self?.pause()
            }
        }
    }

    /// Stops and lets go of the files.
    public func unload() {
        halt()
        outputChanges?.cancel()
        outputChanges = nil
        for track in tracks {
            engine.detach(track.node)
        }
        tracks = []
        position = 0
        duration = 0
    }

    public func play() {
        play(from: position)
    }

    public func play(from seconds: Double) {
        guard duration > 0 else {
            return
        }
        halt()
        position = min(max(0, seconds), duration)
        origin = position
        // Sound starts 50 ms from now (below), so nothing should move before then.
        anchor = position
        anchorAt = .now.advanced(by: .milliseconds(50))
        do {
            try engine.start()
        } catch {
            return
        }
        // A shared start a moment ahead keeps the tracks in step.
        let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        for track in tracks {
            let first = AVAudioFramePosition(position * track.file.processingFormat.sampleRate)
            let count = track.file.length - first
            guard count > 0 else {
                continue
            }
            track.node.scheduleSegment(track.file, startingFrame: first, frameCount: AVAudioFrameCount(count), at: nil)
            track.node.play(at: start)
        }
        isPlaying = true
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Where playback is now, for something drawn on every frame: it moves at an even speed between
    /// the 50 ms reads, so it glides instead of stepping.
    public func position(at now: ContinuousClock.Instant) -> Double {
        guard isPlaying else {
            return position
        }
        return min(max(0, line(at: now)), duration)
    }

    private func line(at now: ContinuousClock.Instant) -> Double {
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
            position = min(max(0, seconds), duration)
        }
    }

    public func setRate(_ rate: Float) {
        if isPlaying {
            anchor = line(at: .now)
            anchorAt = .now
        }
        self.rate = rate
        speed.rate = rate
        // Changing the speed without the pitch takes work even when there is nothing to change.
        speed.bypass = rate == 1
    }

    private func halt() {
        ticker?.cancel()
        ticker = nil
        for track in tracks {
            track.node.stop()
        }
        engine.stop()
        isPlaying = false
    }

    /// Reads where playback is. At the end it stops and goes back to the start.
    private func tick() {
        guard isPlaying else {
            return
        }
        let played = tracks.compactMap { track -> Double? in
            guard let now = track.node.lastRenderTime, let time = track.node.playerTime(forNodeTime: now) else {
                return nil
            }
            return Double(time.sampleTime) / time.sampleRate
        }.max()
        guard let played else {
            return
        }
        place = min(max(origin, origin + played), duration)
        let now = ContinuousClock.now
        if abs(line(at: now) - place) > 0.08 * Double(rate) {
            anchor = place
            anchorAt = now
        }
        if place >= duration {
            halt()
            position = 0
        } else if Int(place) != Int(position) {
            position = place
        }
    }
}
