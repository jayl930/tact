import Foundation

extension Library {
    /// What a new favorite is called until the user types a name: its meeting, else its first person,
    /// else its folder. One name, never several joined.
    public func suggestedName(for filter: TranscriptFilter) -> String? {
        meetings.first { $0.id == filter.meetingID }?.name
            ?? filter.personIDs.first.flatMap(person)?.name
            ?? folders.first { $0.id == filter.folderID }?.name
    }

    /// Puts a filter at the end of the sidebar's favorites, in the next of `colors` colors. Without a
    /// name it takes the suggested one. Days are not kept: a favorite is who and where, not when.
    public func addFavorite(named typed: String, filter: TranscriptFilter, colors: Int) throws {
        let kept = filter.withoutDays
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kept.isEmpty, !favorites.contains(where: { $0.filter == kept }),
              let shown = name.isEmpty ? suggestedName(for: kept) : name else {
            return
        }
        let last = favorites.map(\.position).max() ?? -1
        try save(Favorite(name: shown, colorIndex: favorites.count % max(1, colors), filter: kept, position: last + 1))
    }
}
