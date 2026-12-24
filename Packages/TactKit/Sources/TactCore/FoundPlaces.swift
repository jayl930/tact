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

    public private(set) var text = ""
    public private(set) var places: [Place] = []
    public private(set) var current = 0
    /// Counted up each time the user steps to another place. The text goes to the place being looked
    /// at when this changes, and not when a correction moves `current`: the user did not ask for that.
    public private(set) var steps = 0
    /// When each place's line starts, in the order of `places`. A line's number changes when a
    /// correction takes out a line before it; when it starts does not, so it is known again by this.
    private var starts: [Double] = []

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
    public mutating func step(_ offset: Int) {
        guard !places.isEmpty else {
            return
        }
        current = (current + offset + places.count) % places.count
        steps += 1
    }

    /// For a new search, or a transcript that is opened: looks at `spot`, or at the nearest place there is.
    /// The steps are counted on from `old`, so that taking its place does not look like a step.
    public mutating func start(after old: FoundPlaces, at spot: Int) {
        steps = old.steps
        current = min(max(spot, 0), max(places.count - 1, 0))
    }

    /// For the same search in a transcript that changed: goes on looking at the place `old` looked at.
    /// A place is known again by when its line starts and which time in that line it is. When a correction
    /// took out an earlier place in the same line, this one counts one less, so the last one before it in
    /// that line is taken. When the line has none left, looks at the first place after it, or at the last
    /// one when none follows.
    /// The steps are counted on from `old`, so that a correction does not look like a step.
    public mutating func keep(_ old: FoundPlaces) {
        steps = old.steps
        guard old.places.indices.contains(old.current) else {
            current = 0
            return
        }
        let wasStart = old.starts[old.current]
        let wasNth = old.places[old.current].nth
        let inLine = places.indices.filter { starts[$0] == wasStart }
        // Two people can start a line at the same moment, each on their own track. Those lines keep their
        // order, so the nearest one is the same one.
        let same = inLine.filter { places[$0].nth == wasNth }
        if let nearest = same.min(by: { abs($0 - old.current) < abs($1 - old.current) }) {
            current = nearest
            return
        }
        let earlier = inLine.filter { places[$0].nth < wasNth }
        if let last = earlier.max(by: { places[$0].nth < places[$1].nth }) {
            current = last
            return
        }
        // Its own place is gone.
        let following = places.indices.first { starts[$0] > wasStart }
        current = following ?? max(places.count - 1, 0)
    }
}
