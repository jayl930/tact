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

    /// Every line so far, in the order it was said. A mic line said while the Mac played speech waits a moment
    /// for the text of that: it may be the same words, heard through the speakers. When that takes longer, a
    /// line can still be shortened or go.
    public var lines: [LiveLine] { store.lines }
    /// Where someone is talking right now: their line comes when they pause.
    public private(set) var speaking: Set<TrackKind> = []
    public private(set) var state: State = .off
    /// Whether the microphone is one side of the meeting, see `LiveLook.knowsSides`.
    public var knowsSides: Bool { store.knowsSides }
    /// Who says the lines. It follows the library: a person can be renamed or deleted meanwhile.
    public var names: LiveNames { store.names(person) }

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
    @ObservationIgnored private let patience: Double
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let person: @MainActor (Person.ID) -> Person?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "LiveTranscript")

    /// `patience`: how long a mic line waits for the other side's, in seconds. Both are over at about the same
    /// time, but are heard in batches of half a second and transcribed one after the other.
    /// `person` looks someone up in the library.
    public init(
        engine: any LiveEngine,
        restartDelay: Double = 2,
        patience: Double = 1,
        now: @escaping @Sendable () -> Date = { Date() },
        person: @escaping @MainActor (Person.ID) -> Person? = { _ in nil }
    ) {
        self.engine = engine
        self.restartDelay = restartDelay
        self.patience = patience
        self.now = now
        self.person = person
    }

    /// A recording of a meeting of this mode begins.
    public func begin(_ job: LiveJob, mode: MeetingMode) {
        end()
        self.job = job
        store = LiveLines(mode: mode)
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
        // The lines they wait for don't come any more.
        store.change(person) { $0.stopWaiting() }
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
            store.change(person) { $0.add(line) }
            if store.isWaiting(line.id) {
                stopWaiting(for: line.id)
            }
        case .coming(let start, let end):
            store.change(person) { $0.expect(from: start, to: end) }
        case .speaker(let speaker, let line):
            store.change(person) { $0.tell(speaker, line: line) }
        case .person(let personID, let speaker):
            store.change(person) { $0.name(speaker, as: personID) }
        case .crashed:
            lastCrash = now()
            lost("the helper went away")
        case .failed(let reason):
            lost(reason)
        }
    }

    /// Shows a mic line once it has waited long enough, if it still does.
    private func stopWaiting(for id: LiveLine.ID) {
        Task { [weak self, patience] in
            try? await Task.sleep(for: .seconds(patience))
            guard let self, store.isWaiting(id) else {
                return
            }
            store.change(person) { $0.stopWaiting(for: id) }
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

/// The lines of both sides on one timeline, without what the mic only heard from the speakers, and whose
/// they are.
struct LiveLines {
    private(set) var lines: [LiveLine] = []
    private var numbers = LiveNumbers()
    private let mode: MeetingMode
    /// As they came, by track: a mic line is looked at again when the other side's line arrives after it.
    private var mic: [LiveLine] = []
    private var system: [LiveLine] = []
    /// Mic lines that aren't shown yet: the other side spoke meanwhile, and its line is still to come.
    private var waiting: Set<LiveLine.ID> = []
    /// Where the other side's lines still to come are, in seconds into the recording: the ends by the starts.
    private var coming: [Double: Double] = [:]
    /// Something the Mac played became a line: there is another side.
    var knowsSides: Bool { LiveLook.knowsSides(mode: mode, hasOtherSide: !system.isEmpty) }
    /// How far apart two lines can be and still be the same sound, in seconds. More than `EchoFilter` allows.
    private static let near = 5.0
    /// A piece has up to this much silence around it, in seconds. An overlap no longer than that is someone
    /// speaking right after someone else, not at the same time.
    private static let silence = 0.5
    /// A piece is never longer, in seconds. So when the other side's sound breaks off in the middle of one, what
    /// is said later doesn't wait for it.
    private static let longest = LivePieceCutter.Rules().longest

    init(mode: MeetingMode = .auto) {
        self.mode = mode
    }

    /// Numbers go by what the library says at the time. Before the change too: someone deleted since the
    /// last one comes before whoever is new.
    mutating func change(_ person: (Person.ID) -> Person?, _ change: (inout LiveLines) -> Void) {
        _ = numbers.labels(of: lines, knowsSides: knowsSides, person: person)
        change(&self)
        _ = numbers.labels(of: lines, knowsSides: knowsSides, person: person)
    }

    func names(_ person: (Person.ID) -> Person?) -> LiveNames {
        var numbers = numbers
        let voices = numbers.labels(of: lines, knowsSides: knowsSides, person: person)
        return LiveNames(voices: voices, micIsMe: mode == .online)
    }

    mutating func name(_ speaker: LiveSpeaker, as personID: Person.ID?) {
        numbers.name(speaker, as: personID)
    }

    /// Whose voice a line is that came before that was known. A mic line is told as it came too: what is
    /// left of it is put in again from there.
    mutating func tell(_ speaker: LiveSpeaker, line id: LiveLine.ID) {
        if let index = mic.lastIndex(where: { $0.id == id }) {
            mic[index].speaker = speaker
        }
        if let index = lines.lastIndex(where: { $0.id == id }) {
            lines[index].speaker = speaker
        }
    }

    mutating func add(_ line: LiveLine) {
        switch line.track {
        case .mic:
            mic.append(line)
            if isAwaiting(line) {
                waiting.insert(line.id)
            } else {
                show(line)
            }
        case .system:
            system.append(line)
            // They come in the order they were said, so nothing before this one is to come.
            coming = coming.filter { $0.key > line.start }
            place(line)
            for heard in mic where Self.isNear(heard, line) && !waiting.contains(heard.id) {
                show(heard)
            }
            showAnswered()
        }
    }

    // MARK: Waiting for the other side

    /// See `LiveEvent.coming`.
    mutating func expect(from start: Double, to end: Double?) {
        let end = end ?? start + Self.longest
        coming[start] = end > start ? end : nil
        showAnswered()
    }

    func isWaiting(_ id: LiveLine.ID) -> Bool { waiting.contains(id) }

    /// The line has waited long enough. If it was the other side after all, it goes when that line comes.
    mutating func stopWaiting(for id: LiveLine.ID) {
        if waiting.remove(id) != nil, let line = mic.last(where: { $0.id == id }) {
            show(line)
        }
    }

    /// Nothing more comes.
    mutating func stopWaiting() {
        coming = [:]
        showAnswered()
    }

    private mutating func showAnswered() {
        for line in mic where waiting.contains(line.id) && !isAwaiting(line) {
            stopWaiting(for: line.id)
        }
    }

    private func isAwaiting(_ line: LiveLine) -> Bool {
        let overlap = min(Self.silence, (line.end - line.start) / 2)
        return coming.contains { min(line.end, $0.value) - max(line.start, $0.key) > overlap }
    }

    // MARK: Lines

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
