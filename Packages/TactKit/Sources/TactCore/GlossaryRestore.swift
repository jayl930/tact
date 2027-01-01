import Foundation

extension Glossary {
    /// Puts a removed word back in its place, with what it was heard as. One that was added again since gets
    /// what it was heard as back too.
    public mutating func restore(_ entry: Entry, at place: Int) {
        var entries = entries
        entries.insert(entry, at: min(max(place, 0), entries.count))
        self = Glossary(entries)
    }
}
