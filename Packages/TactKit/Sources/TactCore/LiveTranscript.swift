import Foundation
import Observation
import os
import TactEngineKit

/// The live text of the recording under way, for a view to show. In memory only: it is gone when the
/// recording ends, and the transcript is made from the audio as always.
/// Nothing that goes wrong here reaches the recording. It is tried once more, then there is no live text.
@MainActor
@Observable
public final class LiveTranscript {
    public enum State: Equatable, Sendable {
        /// Nothing is recorded, or no text is made of it now.
        case off
        /// The model is loading. What is said meanwhile comes after that.
        case starting
        case listening
        /// The recording is paused.
        case paused
        /// The Mac is too warm. Goes on by itself; what is said until then is left out.
        case tooWarm
        /// It didn't work, for the rest of this recording.
        case unavailable
    }

    /// Every line so far, in the order it was said. A line can still be shortened or go when it turns out
    /// to be the other side heard through the speakers.
    public var lines: [LiveLine] { store.lines }
    /// Where someone is talking right now: their line comes when they pause.
    public private(set) var speaking: Set<TrackKind> = []
    public private(set) var state: State = .off
    /// Something the Mac played became a line: there is another side.
    public var hasOtherSide: Bool { store.hasOtherSide }

    private var store = LiveLines()
    /// What to begin a session with, while a recording that has live text runs.
    @ObservationIgnored private var job: LiveJob?
    /// The session under way. Events of an earlier one are ignored.
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var events: AsyncStream<LiveEvent>.Continuation?
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var isTooWarm = false
    @ObservationIgnored private var isResting = false
    @ObservationIgnored private var mayRestart = true
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var lastCrash: Date?
    @ObservationIgnored private let engine: any LiveEngine
    @ObservationIgnored private let restartDelay: Double
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "LiveTranscript")

    public init(engine: any LiveEngine, restartDelay: Double = 2, now: @escaping @Sendable () -> Date = { Date() }) {
        self.engine = engine
        self.restartDelay = restartDelay
        self.now = now
    }

    /// A recording begins.
    public func begin(_ job: LiveJob) {
        end()
        self.job = job
        mayRestart = true
        isPaused = false
        isResting = false
        startSession()
        updateState()
    }

    /// The recording is over, or didn't start.
    public func end() {
        guard job != nil else {
            return
        }
        job = nil
        endSession()
        store = LiveLines()
        updateState()
    }

    public func pause() {
        isPaused = true
        updateState()
    }

    public func resume() {
        isPaused = false
        updateState()
    }

    /// Text was begun for the recording under way, whether or not it is made right now.
    public var hasBegun: Bool { job != nil }

    /// Stops making text and keeps what there is, or goes on after that. What is said meanwhile is left out.
    public func setResting(_ resting: Bool) {
        guard isResting != resting else {
            return
        }
        isResting = resting
        if resting {
            endSession()
        } else {
            startSession()
        }
        updateState()
    }

    /// Ends the session when the Mac gets too warm, which also gives the model's work back to the Mac, and
    /// begins another once it has cooled down.
    public func setTooWarm(_ tooWarm: Bool) {
        guard isTooWarm != tooWarm else {
            return
        }
        isTooWarm = tooWarm
        if tooWarm {
            endSession()
        } else {
            startSession()
        }
        updateState()
    }

    /// Whether live text can be why the helper crashed: it was running in it then. A transcription that went
    /// down with it did nothing wrong. Live text gives up after its second crash, so this can't go on.
    public var explainsCrash: Bool {
        session != nil || lastCrash.map { now().timeIntervalSince($0) < 5 } ?? false
    }

    private func startSession() {
        guard var job, !isTooWarm, !isResting, session == nil, state != .unavailable else {
            return
        }
        // A new id each time, so nothing of an earlier session is taken for this one's.
        job.id = UUID()
        let id = job.id
        session = id
        // One reader for all of a session's events keeps them in order.
        let (events, continuation) = AsyncStream.makeStream(of: LiveEvent.self)
        self.events = continuation
        Task { [weak self] in
            for await event in events {
                self?.handle(event, from: id)
            }
        }
        engine.start(job) { continuation.yield($0) }
    }

    private func endSession() {
        restart?.cancel()
        restart = nil
        if session != nil {
            engine.end()
        }
        forgetSession()
    }

    private func forgetSession() {
        session = nil
        events?.finish()
        events = nil
        isReady = false
        speaking = []
    }

    private func handle(_ event: LiveEvent, from id: UUID) {
        guard session == id else {
            return
        }
        switch event {
        case .ready:
            isReady = true
            updateState()
        case .speaking(let track, true):
            speaking.insert(track)
        case .speaking(let track, false):
            speaking.remove(track)
        case .line(let line):
            store.add(line)
        case .crashed:
            lastCrash = now()
            lost("the helper went away")
        case .failed(let reason):
            lost(reason)
        }
    }

    private func lost(_ reason: String) {
        logger.error("Live text stopped: \(reason, privacy: .public)")
        forgetSession()
        guard mayRestart else {
            state = .unavailable
            return
        }
        mayRestart = false
        updateState()
        restart = Task { [weak self, restartDelay] in
            try? await Task.sleep(for: .seconds(restartDelay))
            guard !Task.isCancelled else {
                return
            }
            self?.startSession()
        }
    }

    private func updateState() {
        if job == nil {
            state = .off
        } else if state != .unavailable {
            state = isResting ? .off : isTooWarm ? .tooWarm : isPaused ? .paused : isReady ? .listening : .starting
        }
    }
}

/// The lines of both sides on one timeline, without what the mic only heard from the speakers.
struct LiveLines {
    private(set) var lines: [LiveLine] = []
    /// As they came, by track: a mic line is looked at again when the other side's line arrives after it.
    private var mic: [LiveLine] = []
    private var system: [LiveLine] = []
    var hasOtherSide: Bool { !system.isEmpty }
    /// How far apart two lines can be and still be the same sound, in seconds. More than `EchoFilter` allows.
    private static let near = 5.0

    mutating func add(_ line: LiveLine) {
        switch line.track {
        case .mic:
            mic.append(line)
            show(line)
        case .system:
            system.append(line)
            place(line)
            for heard in mic where Self.isNear(heard, line) {
                show(heard)
            }
        }
    }

    /// Puts a mic line in with what is left of it, or takes it out.
    private mutating func show(_ line: LiveLine) {
        lines.removeAll { $0.id == line.id }
        let remote = system.filter { Self.isNear($0, line) }.map(\.utterance)
        guard let kept = EchoFilter.dropEchoes(mic: [line.utterance], system: remote).first else {
            return
        }
        var line = line
        line.start = kept.start
        line.end = kept.end
        line.text = kept.text
        line.wordStarts = kept.wordStarts
        place(line)
    }

    /// Lines arrive once they are over, so a long one can have begun before one that is already there.
    private mutating func place(_ line: LiveLine) {
        let index = lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0
        lines.insert(line, at: index)
    }

    private static func isNear(_ a: LiveLine, _ b: LiveLine) -> Bool {
        a.start <= b.end + near && b.start <= a.end + near
    }
}

extension LiveLine {
    fileprivate var utterance: Utterance {
        Utterance(start: start, end: end, text: text, wordStarts: wordStarts)
    }
}
