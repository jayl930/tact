import Foundation

/// What the list of notes is narrowed to.
public struct ListNarrowing: Equatable, Sendable {
    public let filter: TranscriptFilter
    /// The search as it is typed, and the one the list has the answer to.
    public let typed: String
    public let query: String

    public init(filter: TranscriptFilter, typed: String, query: String) {
        self.filter = filter
        self.typed = typed.trimmingCharacters(in: .whitespaces)
        // An emptied search shows everything at once, whatever was answered last.
        self.query = self.typed.isEmpty ? "" : query
    }

    var isEmpty: Bool { filter.isEmpty && typed.isEmpty }
}

/// The open note, and what the list was narrowed to when it was listed there. A change made to the note itself,
/// another speaker or a corrected word, may take it out of that. It stays in the list all the same, or the page
/// would go on to another note in the middle of it: until the list is narrowed otherwise, or another note is open.
public struct ListedNote: Equatable, Sendable {
    private let id: Recording.ID
    private let narrowing: ListNarrowing

    /// Nil when nothing can take it out of the list: every note is in one that isn't narrowed.
    public init?(_ id: Recording.ID?, under narrowing: ListNarrowing) {
        guard let id, !narrowing.isEmpty else {
            return nil
        }
        self.id = id
        self.narrowing = narrowing
    }

    /// The note that is in the list whether it still fits or not. Nil once another one is open, or the list is
    /// narrowed to something else.
    public func staying(open: Recording.ID?, under narrowing: ListNarrowing) -> Recording.ID? {
        open == id && narrowing == self.narrowing ? id : nil
    }
}
