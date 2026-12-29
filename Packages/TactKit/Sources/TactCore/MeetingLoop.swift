import Foundation

/// Which meeting the popover shows. The saved meetings go round in a loop, in the library's order, and
/// "New meeting" is beside it, not in it: it takes the shown meeting's place and gives it back.
///
/// The cards lie in a row that has no end, at places counted from 0 in both directions. A step only ever
/// goes one place on, so the row never has to run back from the last meeting to the first. The meeting
/// shown is kept by its id, and what lies at the other places follows from it: a meeting that is
/// reordered, added or deleted changes its neighbours, never the one that is shown.
public struct MeetingLoop: Equatable, Sendable {
    /// Where in the row the shown meeting lies.
    public private(set) var place = 0
    /// The saved meeting shown, or the one "New meeting" goes back to.
    private var shown: Meeting.ID?
    private var picksNew = false

    public init(shown: Meeting.ID? = nil) {
        self.shown = shown
    }

    /// "New meeting" is shown: it was asked for, or there is no other.
    public func isNew(in ids: [Meeting.ID]) -> Bool {
        picksNew || ids.isEmpty
    }

    /// The saved meeting shown, nil for "New meeting".
    public func current(in ids: [Meeting.ID]) -> Meeting.ID? {
        isNew(in: ids) ? nil : meeting(at: place, in: ids)
    }

    /// The meeting that lies at a place, nil when none is saved. One that was deleted while it was shown
    /// makes way for the first.
    public func meeting(at other: Int, in ids: [Meeting.ID]) -> Meeting.ID? {
        guard !ids.isEmpty else {
            return nil
        }
        let start = shown.flatMap { ids.firstIndex(of: $0) } ?? 0
        let index = (start + other - place) % ids.count
        return ids[index < 0 ? index + ids.count : index]
    }

    /// The places to draw around the shown one: `reach` to either side, so a few quick steps never come
    /// to an empty one. A meeting that is alone lies there once.
    public func places(in ids: [Meeting.ID], reach: Int = 4) -> [Int] {
        switch ids.count {
        case 0: []
        case 1: [place]
        default: Array(place - reach...place + reach)
        }
    }

    /// Goes that many places on, or back when below 0. From "New meeting" any step only goes back to the
    /// meeting shown before, and a meeting that is alone stays where it is.
    public mutating func step(_ steps: Int, in ids: [Meeting.ID]) {
        guard steps != 0, !ids.isEmpty else {
            return
        }
        if picksNew {
            picksNew = false
        } else if ids.count > 1 {
            shown = meeting(at: place + steps, in: ids)
            place += steps
        }
    }

    public mutating func openNew() {
        picksNew = true
    }

    public mutating func closeNew() {
        picksNew = false
    }

    /// Shows this meeting where the shown one lies, or "New meeting" when it is not a saved one.
    public mutating func show(_ id: Meeting.ID?, in ids: [Meeting.ID]) {
        guard let id, ids.contains(id) else {
            picksNew = true
            return
        }
        shown = id
        picksNew = false
    }

    /// The shown card lies at another place in the row, and the others around it as before: for cards that
    /// take over from another row without a jump.
    public mutating func lie(at place: Int) {
        self.place = place
    }

    /// Keeps to the meeting that is shown now, when the one before was deleted or none was saved yet.
    public mutating func settle(in ids: [Meeting.ID]) {
        shown = meeting(at: place, in: ids)
    }
}
