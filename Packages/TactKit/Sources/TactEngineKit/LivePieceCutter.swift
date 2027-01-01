import Foundation

/// A stretch of speech to transcribe.
public struct LivePiece: Sendable, Equatable {
    /// Seconds into the recording.
    public var start: Double
    public var samples: [Float]

    public init(start: Double, samples: [Float]) {
        self.start = start
        self.samples = samples
    }

    public var duration: Double { Double(samples.count) / AudioSamples.sampleRate }
}

/// Cuts one track into pieces as it arrives, going by how likely speech is in each window of 32 ms: at a
/// pause, or when someone talks on without one. Silence never becomes a piece.
public struct LivePieceCutter: Sendable {
    public struct Rules: Sendable {
        /// Speech begins at this probability, as in the transcript's own speech detection, and stops counting
        /// as such below `quiet`.
        public var speech: Float = 0.3
        public var quiet: Float = 0.15
        /// A pause this long ends a piece.
        public var pause = 0.5
        /// Kept before the first and after the last sound, so soft starts and ends aren't cut off.
        public var padding = 0.25
        /// Nonstop speech is cut at this length, at the likeliest gap between words in the last `reach` seconds.
        public var longest = 12.0
        public var reach = 1.5
        /// Less speech than this between two pauses is a noise.
        public var shortest = 0.25
        /// A piece shorter than this, in seconds of audio, goes on through a `pause`.
        public var settled = 0.0
        /// A pause this long ends a piece however short it is. Nil: only `pause` counts.
        public var silence: Double?

        public init() {}

        /// For voice typing. Nobody reads along, and the model writes better text and punctuation from whole
        /// sentences (it takes up to 35 s at once), so a piece only ends early when enough was said for one.
        public static let typing: Rules = {
            var rules = Rules()
            rules.longest = 28
            rules.shortest = 0.15
            rules.settled = 12
            rules.silence = 4
            return rules
        }()
    }

    /// Samples per probability.
    public static let window = 512
    private static let rate = AudioSamples.sampleRate

    private struct Open {
        /// All of these count samples since `origin`.
        var start: Int
        /// When it last went quiet, while it still is.
        var quietSince: Int?
        /// Windows with speech in them.
        var speech = 0
        /// It goes on from a piece that was cut for its length, so even a little speech in it is real.
        var continues = false
        var probabilities: [(at: Int, value: Float)] = []
    }

    private let rules: Rules
    /// Seconds into the recording of the first sample.
    private var origin: Double
    /// What may still become part of a piece, from `kept` on.
    private var samples: [Float] = []
    private var kept = 0
    /// Up to here the probabilities are known.
    private var judged = 0
    private var open: Open?

    public init(startingAt start: Double = 0, rules: Rules = Rules()) {
        self.rules = rules
        origin = start
    }

    /// Someone is talking, or stopped so recently that it may go on.
    public var isSpeaking: Bool { open != nil }

    /// Where the piece under way begins, in seconds into the recording.
    public var speakingSince: Double? { open.map { origin + Double($0.start) / Self.rate } }

    /// Where the next sample belongs, in seconds.
    public var end: Double { origin + Double(kept + samples.count) / Self.rate }

    /// The pieces that `new` finishes. `probabilities` belong to the next windows not judged yet; samples
    /// short of a window are judged with a later call.
    public mutating func add(_ new: [Float], probabilities: [Float]) -> [LivePiece] {
        samples += new
        let pieces = probabilities.compactMap { judge($0) }
        dropUnneeded()
        return pieces
    }

    /// Ends the piece under way, if there is one: the recording is paused, or audio is missing. What comes
    /// next begins at `start`.
    public mutating func finish(nextStart start: Double? = nil) -> LivePiece? {
        let total = kept + samples.count
        let piece = open.flatMap { close($0, at: $0.quietSince.map { min($0 + Self.count(rules.padding), total) } ?? total) }
        self = LivePieceCutter(startingAt: start ?? end, rules: rules)
        return piece
    }

    private mutating func judge(_ probability: Float) -> LivePiece? {
        let at = judged
        judged += Self.window
        guard var piece = open else {
            if probability >= rules.speech {
                var first = Open(start: max(kept, at - Self.count(rules.padding)))
                first.speech = 1
                first.probabilities = [(at, probability)]
                open = first
            }
            return nil
        }
        piece.probabilities.append((at, probability))
        if probability >= rules.speech {
            piece.speech += 1
            piece.quietSince = nil
        } else if probability < rules.quiet, piece.quietSince == nil {
            piece.quietSince = at
        }
        if let quiet = piece.quietSince, endsPiece(pause: judged - quiet, after: judged - piece.start) {
            open = nil
            return close(piece, at: min(quiet + Self.count(rules.padding), judged))
        }
        if judged - piece.start >= Self.count(rules.longest) {
            return cut(piece)
        }
        open = piece
        return nil
    }

    /// Both count samples: of the pause so far, and of the piece with it.
    private func endsPiece(pause: Int, after length: Int) -> Bool {
        if let silence = rules.silence, pause >= Self.count(silence) {
            return true
        }
        return pause >= Self.count(rules.pause) && length >= Self.count(rules.settled)
    }

    /// Ends a piece that got too long where a gap between words is likeliest; the rest goes on as the next.
    private mutating func cut(_ piece: Open) -> LivePiece? {
        let earliest = judged - Self.count(rules.reach)
        // The last of equals, so a piece is as long as it may be.
        let quietest = piece.probabilities.filter { $0.at >= earliest }.reversed().min { $0.value < $1.value }
        let cut = quietest.map { $0.at + Self.window / 2 } ?? judged
        let finished = close(piece, at: cut)
        var rest = Open(start: cut)
        rest.probabilities = piece.probabilities.filter { $0.at >= cut }
        rest.speech = rest.probabilities.count { $0.value >= rules.speech }
        rest.quietSince = piece.quietSince.map { max($0, cut) }
        rest.continues = true
        open = rest
        return finished
    }

    /// The audio of `piece` up to `end`. Nothing before `end` is used again.
    private mutating func close(_ piece: Open, at end: Int) -> LivePiece? {
        let audio = Array(samples[(piece.start - kept)..<(end - kept)])
        drop(before: end)
        guard piece.speech > 0, piece.continues || piece.speech * Self.window >= Self.count(rules.shortest) else {
            return nil
        }
        return LivePiece(start: origin + Double(piece.start) / Self.rate, samples: audio)
    }

    /// In silence only the padding of a piece that may begin next is kept.
    private mutating func dropUnneeded() {
        if open == nil {
            drop(before: judged - Self.count(rules.padding))
        }
    }

    private mutating func drop(before index: Int) {
        guard index > kept else {
            return
        }
        samples.removeFirst(min(index - kept, samples.count))
        kept = index
    }

    private static func count(_ seconds: Double) -> Int { Int(seconds * rate) }
}

/// Tells which lines are still to come from one track, by what its cutter did with the latest audio.
public struct LiveOutlook: Sendable {
    private var since: Double?

    public init() {}

    /// `pieces` were finished since the last call, and what is under way now began at `speakingSince`.
    public mutating func note(_ pieces: [LivePiece], speakingSince: Double?) -> [LiveEvent] {
        var events = pieces.map { LiveEvent.coming(start: $0.start, end: $0.start + $0.duration) }
        if let since, since != speakingSince, !pieces.contains(where: { $0.start == since }) {
            // It was only a noise.
            events.append(.coming(start: since, end: since))
        }
        if let speakingSince, speakingSince != since {
            events.append(.coming(start: speakingSince, end: nil))
        }
        since = speakingSince
        return events
    }
}

/// Pieces waiting to be transcribed. When the Mac can't keep up the oldest go: live text that comes a
/// minute late is worth less than the text of what is said now, and the transcript has all of it. What is
/// dictated is nowhere else: it gets a backlog without a limit.
public struct LiveBacklog: Sendable {
    public struct Entry: Sendable, Equatable {
        /// Also the id of the line it becomes.
        public var id: UUID
        public var track: TrackKind
        public var piece: LivePiece

        public init(id: UUID = UUID(), track: TrackKind, piece: LivePiece) {
            self.id = id
            self.track = track
            self.piece = piece
        }
    }

    private let limit: Double
    private var entries: [Entry] = []

    /// `limit`: seconds of audio. With `.infinity` nothing ever goes.
    public init(limit: Double = 60) {
        self.limit = limit
    }

    /// Returns the pieces that had to go.
    public mutating func add(_ entry: Entry) -> [Entry] {
        entries.append(entry)
        var dropped: [Entry] = []
        while entries.count > 1, entries.reduce(0, { $0 + $1.piece.duration }) > limit {
            dropped.append(entries.removeFirst())
        }
        return dropped
    }

    public mutating func next() -> Entry? {
        entries.isEmpty ? nil : entries.removeFirst()
    }
}
