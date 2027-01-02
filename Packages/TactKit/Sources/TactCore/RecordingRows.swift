import Foundation

/// The rows of `Library.recordings`, newest first, and where each of them is. Views ask for one by its id
/// every time they draw, so that never goes through the list.
struct RecordingRows {
    private(set) var all: [Recording]
    private var places: [Recording.ID: Int] = [:]

    init(_ all: [Recording] = []) {
        self.all = all
        findPlaces(from: all.startIndex)
    }

    subscript(id: Recording.ID) -> Recording? {
        places[id].map { all[$0] }
    }

    /// Puts a row where the one with its id is, or where a new one belongs. Returns the one it replaced.
    mutating func put(_ row: Recording) -> Recording? {
        guard let place = places[row.id] else {
            let place = all.firstIndex { $0.startedAt < row.startedAt } ?? all.endIndex
            all.insert(row, at: place)
            findPlaces(from: place)
            return nil
        }
        let old = all[place]
        all[place] = row
        return old
    }

    mutating func remove(_ id: Recording.ID) -> Recording? {
        guard let place = places.removeValue(forKey: id) else {
            return nil
        }
        let old = all.remove(at: place)
        findPlaces(from: place)
        return old
    }

    /// The rows from `start` on have moved.
    private mutating func findPlaces(from start: Int) {
        for place in start..<all.endIndex {
            places[all[place].id] = place
        }
    }
}
