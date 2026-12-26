/// How much sound there is on a track, in seconds.
public struct SoundAmount: Sendable, Equatable {
    /// Everything loud, chimes and short answers too: what would be lost with the track.
    public var all = 0.0
    /// Only sound that goes on, as `SoundRuns` counts it: what tells an online meeting.
    public var long = 0.0

    public init(all: Double = 0, long: Double = 0) {
        self.all = all
        self.long = long
    }
}

/// Adds up the stretches of a track in which something goes on sounding, like a voice or music. A chime is
/// over too soon to count, however many there are. Counts in the track's own time: a pause takes none,
/// and audio that went missing is the silence written in its place.
struct SoundRuns: Sendable, Equatable {
    /// Seconds of quiet that end a stretch; a shorter gap, as between words, is part of it.
    static let gap = 0.5
    /// Seconds a stretch has to last to count.
    static let shortest = 2.0

    private let sampleRate: Double
    /// All that is loud, in frames, however short.
    private var loud: Int64 = 0
    /// The stretches that are over and count, in frames.
    private var counted: Int64 = 0
    /// The last stretch; it may go on.
    private var last: Range<Int64>?

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    /// The length of all stretches that count, with the one that may go on.
    var seconds: Double { Double(counted + countedLength(of: last)) / sampleRate }

    var amount: SoundAmount { SoundAmount(all: Double(loud) / sampleRate, long: seconds) }

    /// `frames` that are loud and end at `end`, counted from the start of the track. In time order.
    mutating func add(frames: Int64, endingAt end: Int64) {
        guard frames > 0 else {
            return
        }
        loud += frames
        let start = end - frames
        if let last, Double(start - last.upperBound) < Self.gap * sampleRate {
            self.last = last.lowerBound..<max(last.upperBound, end)
        } else {
            counted += countedLength(of: last)
            last = start..<end
        }
    }

    private func countedLength(of stretch: Range<Int64>?) -> Int64 {
        guard let stretch, Double(stretch.count) >= Self.shortest * sampleRate else {
            return 0
        }
        return Int64(stretch.count)
    }
}
