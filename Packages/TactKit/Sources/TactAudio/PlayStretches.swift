import Foundation

/// The stretches of a recording that play one after another, and which place is heard after how many seconds.
/// Everything from some place on is one stretch, up to the end.
struct PlayStretches: Equatable, Sendable {
    struct Stretch: Equatable, Sendable {
        /// Seconds in the recording.
        let place: ClosedRange<Double>
        /// Seconds of the stretches before it.
        let before: Double
    }

    /// In order and apart from each other. Never empty.
    let all: [Stretch]
    /// Seconds of all of them.
    let total: Double
    /// Where the last one ends.
    let end: Double

    /// Takes places that are in order and apart from each other. What is past the recording's end is left
    /// out. Nil when nothing is left.
    init?(_ places: [ClosedRange<Double>], duration: Double) {
        var all: [Stretch] = []
        var total = 0.0
        for place in places {
            let (start, end) = (max(0, place.lowerBound), min(place.upperBound, duration))
            guard end > start else {
                continue
            }
            all.append(Stretch(place: start...end, before: total))
            total += end - start
        }
        guard let last = all.last else {
            return nil
        }
        self.all = all
        self.total = total
        end = last.place.upperBound
    }

    /// The place itself when it is in a stretch, or else the start of the next one. Nil after the last.
    func next(from place: Double) -> Double? {
        all.first { $0.place.upperBound > place }.map { max(place, $0.place.lowerBound) }
    }

    /// Where a click or a drag to `place` lands: as `next`, and after the last stretch at that one's start.
    func landing(at place: Double) -> Double {
        next(from: place) ?? all.last?.place.lowerBound ?? place
    }

    /// What is still to play from `place` on.
    func rest(from place: Double) -> PlayStretches? {
        PlayStretches(all.filter { $0.place.upperBound > place }.map { max(place, $0.place.lowerBound)...$0.place.upperBound }, duration: end)
    }

    /// The place that is heard after so many seconds. Where one stretch ends, that is the next one's start.
    func place(after played: Double) -> Double {
        let stretch = all.last { $0.before <= played } ?? all[0]
        return min(stretch.place.lowerBound + max(0, played - stretch.before), stretch.place.upperBound)
    }

    /// How many seconds are heard before `place`. Between two stretches, all of the ones before it.
    func played(until place: Double) -> Double {
        guard let stretch = all.last(where: { $0.place.lowerBound <= place }) else {
            return 0
        }
        return stretch.before + min(place, stretch.place.upperBound) - stretch.place.lowerBound
    }
}
