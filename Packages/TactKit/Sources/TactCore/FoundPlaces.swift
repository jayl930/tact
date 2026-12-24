import Foundation
import TactEngineKit

/// Every place the search is said in the open transcript, in order, and the one being looked at.
public struct FoundPlaces: Equatable, Sendable {
    public struct Place: Equatable, Sendable {
        /// The line, and which time in that line.
        public let line: Int
        public let nth: Int

        public init(line: Int, nth: Int) {
            self.line = line
            self.nth = nth
        }
    }

    /// A place that was being looked at, and whether it had not been shown yet (`unseen`). The search keeps
    /// this for a transcript as it was, to look at the same place when the transcript is like that again.
    public struct Spot: Equatable, Sendable {
        public let current: Int
        public let unseen: Bool

        public init(current: Int, unseen: Bool = false) {
            self.current = current
            self.unseen = unseen
        }
    }

    public private(set) var text = ""
    public private(set) var places: [Place] = []
    public private(set) var current = 0
    /// Counted up each time the user steps to another place. The text goes to the place being looked
    /// at when this changes, and not when a correction moves `current`: the user did not ask for that.
    public private(set) var steps = 0
    /// The place being looked at has not been shown: the one that was is gone from the transcript, and
    /// this is the one after it. The text did not go there, since a correction does not move it. So a
    /// step forward goes to this one and not past it, and a step back to the one before it.
    public private(set) var unseen = false
    /// When each place's line starts, in the order of `places`. A line's number changes when a
    /// correction takes out a line before it; when it starts does not, so it is known again by this.
    private var starts: [Double] = []

    /// The place being looked at, to be kept and given to `keep` later.
    public var spot: Spot { Spot(current: current, unseen: unseen) }

    /// Lines are read trimmed, as a paragraph shows them.
    public init(_ text: String = "", in result: MeetingResult? = nil) {
        self.text = text
        guard !text.isEmpty, let result else {
            return
        }
        for (line, segment) in result.segments.enumerated() {
            let count = TextMatch.ranges(of: text, in: segment.text.trimmingCharacters(in: .whitespacesAndNewlines)).count
            places += (0..<count).map { Place(line: line, nth: $0) }
            starts += Array(repeating: segment.start, count: count)
        }
    }

    /// Goes around at both ends. It counts with only one place too: that brings it back into view.
    /// It also counts when it stays on a place that is `unseen`: that brings the text there.
    public mutating func step(_ offset: Int) {
        guard !places.isEmpty else {
            return
        }
        let offset = unseen && offset > 0 ? offset - 1 : offset
        unseen = false
        current = (current + offset + places.count) % places.count
        steps += 1
    }

    /// For a new search, or a transcript that is opened: looks at `spot`, or at the nearest place there is.
    /// The text is brought there, so it is not `unseen`.
    /// The steps are counted on from `old`, so that taking its place does not look like a step.
    public mutating func start(after old: FoundPlaces, at spot: Int) {
        steps = old.steps
        unseen = false
        current = min(max(spot, 0), max(places.count - 1, 0))
    }

    /// For the same search in a transcript that changed: goes on looking at the place `old` looked at.
    /// A place is known again by when its line starts and which time in that line it is. Two people can
    /// start a line at the same moment, each on their own track: those lines keep their order, so of
    /// their places the one that comes as far along among them as before is taken.
    /// When a correction left the line fewer places than that, the last one before it in the line is
    /// taken. When the line has none left, the first place after it is, or the first of all when none
    /// follows, as stepping goes around. The text was not brought to that one, so it is `unseen`.
    /// When `old` had no place to look at, as when a word was replaced everywhere and that is undone,
    /// looks at `spot`: the place last looked at in the transcript as it is now, or the nearest there is.
    /// If it had not been shown then, it still has not been, since the text did not move: it is `unseen`.
    ///
    /// Only the count tells the places in one line apart. A correction that adds or removes one there
    /// before the one being looked at moves the mark to its neighbour in that line. So does one in a line
    /// that starts at the same moment, among the places of the two. The text does not move for it.
    /// The steps are counted on from `old`, so that a correction does not look like a step.
    public mutating func keep(_ old: FoundPlaces, else spot: Spot? = nil) {
        steps = old.steps
        unseen = false
        guard old.places.indices.contains(old.current) else {
            current = min(max(spot?.current ?? 0, 0), max(places.count - 1, 0))
            unseen = !places.isEmpty && spot?.unseen == true
            return
        }
        let wasStart = old.starts[old.current]
        let wasNth = old.places[old.current].nth
        let inLine = places.indices.filter { starts[$0] == wasStart }
        let same = inLine.filter { places[$0].nth == wasNth }
        if !same.isEmpty {
            // Not the nearest by number: a place added or removed in an earlier line shifts them all.
            let before = old.places.indices.filter { index in
                index < old.current && old.starts[index] == wasStart && old.places[index].nth == wasNth
            }.count
            current = same[min(before, same.count - 1)]
            unseen = old.unseen
            return
        }
        let earlier = inLine.filter { places[$0].nth < wasNth }
        if let last = earlier.max(by: { places[$0].nth < places[$1].nth }) {
            current = last
            unseen = old.unseen
            return
        }
        // Its line says it no more.
        current = places.indices.first { starts[$0] > wasStart } ?? 0
        unseen = !places.isEmpty
    }
}
