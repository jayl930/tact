import Foundation

/// What views show of all recordings at once. It is worked out as the library reads its tables and follows each row
/// that changes, so drawing a count or a list of people never goes through the recordings.
extension Library {
    func workOutTotals() {
        orderPeople()
        countFavorites()
        countFiles()
    }

    /// One row changed, came (no `old`) or went (no `new`).
    func followRow(from old: Recording?, to new: Recording?) {
        if old?.startedAt != new?.startedAt || old?.people != new?.people {
            orderPeople()
        }
        for favorite in favorites {
            let filter = favorite.filter
            let change = Self.count(new, filter) - Self.count(old, filter)
            if change != 0 {
                favoriteCounts[favorite.id, default: 0] += change
            }
        }
        for folder in folders {
            let change = Self.count(new, folder) - Self.count(old, folder)
            if change != 0 {
                fileCounts[folder.id, default: 0] += change
            }
        }
    }

    func orderPeople() {
        var last: [Person.ID: Date] = [:]
        for recording in recordings {
            for id in recording.people {
                last[id] = max(last[id] ?? .distantPast, recording.startedAt)
            }
        }
        let order = people.sorted { a, b in
            guard a.isMe == b.isMe else {
                return b.isMe
            }
            let (x, y) = (last[a.id] ?? .distantPast, last[b.id] ?? .distantPast)
            return x == y ? a.name < b.name : x > y
        }
        // A view that shows them is drawn again for a change only.
        if peopleByRecentMeeting != order {
            peopleByRecentMeeting = order
        }
    }

    func countFavorites() {
        var counts: [Favorite.ID: Int] = [:]
        for favorite in favorites {
            let filter = favorite.filter
            counts[favorite.id] = recordings.reduce(0) { $0 + Self.count($1, filter) }
        }
        if favoriteCounts != counts {
            favoriteCounts = counts
        }
    }

    func countFiles() {
        var counts: [Folder.ID: Int] = [:]
        for folder in folders {
            counts[folder.id] = recordings.reduce(0) { $0 + Self.count($1, folder) }
        }
        if fileCounts != counts {
            fileCounts = counts
        }
    }

    private static func count(_ recording: Recording?, _ filter: TranscriptFilter) -> Int {
        recording.map(filter.matches) == true ? 1 : 0
    }

    private static func count(_ recording: Recording?, _ folder: Folder) -> Int {
        recording?.files(in: folder).count ?? 0
    }
}

extension Recording {
    /// Whoever was expected or is named among its speakers.
    fileprivate var people: [Person.ID] { attendeeIDs + namedSpeakers }

    /// Its files that are in a folder, or were when Tact last saw them.
    public func files(in folder: Folder) -> [FileKind] {
        let inside = folder.path + "/"
        var kinds: [FileKind] = []
        if summaryPath?.hasPrefix(inside) == true {
            kinds.append(.summary)
        }
        if exportPath?.hasPrefix(inside) == true {
            kinds.append(.transcript)
        }
        return kinds
    }
}
