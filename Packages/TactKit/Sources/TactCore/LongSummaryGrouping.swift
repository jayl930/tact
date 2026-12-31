import Foundation

// Which notes belong together: the sections of the minutes, and the groups inside a long one.
extension LongSummary {
    /// An entry of the table of contents, with the headings that go into it.
    struct Section: Equatable, Sendable {
        var title: String
        var headings: [Heading]
    }

    /// Notes that belong together inside one section. No title when the section has only one group.
    struct NoteGroup: Equatable, Sendable {
        var title: String?
        var notes: [String]
    }

    struct Topic: Equatable, Sendable {
        var title: String
        var groups: [NoteGroup]
    }

    /// The most notes a topic has before it gets groups inside it.
    static let mostNotes = 25

    /// The headings as an outline ("1. Title: C1-2, C3-1") groups them. Each goes to the first entry that
    /// names it; one that no entry names is a section of its own, so an outline that can't be read
    /// loses nothing. In the order they first came up.
    static func grouped(_ headings: [Heading], by outline: String) -> [Section] {
        var left = headings
        var sections: [Section] = []
        for line in outline.replacingOccurrences(of: "**", with: "").split(whereSeparator: \.isNewline) {
            let marked = MarkedLine(String(line))
            let matches = marked.text.matches(of: /C\d+-\d+/).filter { !follows($0.range.lowerBound, aLetterIn: marked.text) }
            let ids = matches.map { String($0.output) }
            let start = matches.first?.range.lowerBound ?? marked.text.endIndex
            if marked.number != nil {
                let name = marked.text[..<start].trimmingCharacters(in: CharacterSet(charactersIn: " -–—([|"))
                sections.append(Section(title: title(name), headings: []))
            } else if sections.isEmpty || start != marked.text.startIndex {
                // Neither an entry nor ids under one: something the model said around its answer.
                continue
            }
            if !sections.isEmpty {
                sections[sections.count - 1].headings += left.filter { ids.contains($0.id) }
                left.removeAll { ids.contains($0.id) }
            }
        }
        sections += left.map { Section(title: $0.title, headings: [$0]) }

        let order = Dictionary(headings.enumerated().map { ($0.element.id, $0.offset) }) { first, _ in first }
        func place(_ heading: Heading?) -> Int {
            heading.flatMap { order[$0.id] } ?? headings.count
        }
        return sections.filter { !$0.headings.isEmpty }.map { section in
            let members = section.headings.sorted { place($0) < place($1) }
            let name = isPlaceholder(section.title) ? members.first?.title ?? section.title : section.title
            return Section(title: name, headings: members)
        }.sorted { place($0.headings.first) < place($1.headings.first) }
    }

    /// Whether a Latin letter comes right before `place`: the "C2-2026" in "SOC2-2026" is no id.
    private static func follows(_ place: String.Index, aLetterIn text: String) -> Bool {
        text[..<place].last.map { $0.isASCII && $0.isLetter } ?? false
    }

    /// Whether a model left the example's word where the title goes.
    private static func isPlaceholder(_ title: String) -> Bool {
        title.count < 2 || ["제목", "주제", "주제 제목", "최종 주제", "title", "topic", "topic title"].contains(title.lowercased())
    }

    /// The notes in groups, as an answer ("1. Title: 1, 4, 7") splits them. Notes it forgot go with the
    /// last group it names. One group without a title when it names fewer than two.
    static func split(_ notes: [String], by answer: String) -> [NoteGroup] {
        var left = Array(notes.indices)
        var groups: [(title: String, places: [Int])] = []
        for line in answer.replacingOccurrences(of: "**", with: "").split(whereSeparator: \.isNewline) {
            let marked = MarkedLine(String(line))
            // "3, 5~8 (notes: 5)": a range counts as every number in it, a remark at the end as none.
            let entry = marked.text.hasSuffix(")") ? marked.text.lastIndex(of: "(").map { marked.text[..<$0] } : nil
            guard marked.number != nil, let colon = (entry ?? marked.text[...]).lastIndex(where: { ":：".contains($0) }) else {
                continue
            }
            let listed = marked.text[colon...].prefix { $0 != "(" }
            let ranges = listed.matches(of: /(\d+)(?:\s*[-~–]\s*(\d+))?/).compactMap { match -> ClosedRange<Int>? in
                guard let first = Int(match.output.1) else {
                    return nil
                }
                return first...max(first, match.output.2.flatMap { Int($0) } ?? first)
            }
            let places = left.filter { place in ranges.contains { $0.contains(place + 1) } }
            if !places.isEmpty {
                left.removeAll { places.contains($0) }
                groups.append((title: title(String(marked.text[..<colon])), places: places))
            }
        }
        guard groups.count > 1 else {
            return [NoteGroup(title: nil, notes: notes)]
        }
        groups[groups.count - 1].places += left
        return groups.map { (title: $0.title, places: $0.places.sorted()) }
            .sorted { ($0.places.first ?? 0) < ($1.places.first ?? 0) }
            .map { group in NoteGroup(title: group.title, notes: group.places.map { notes[$0] }) }
    }

    /// The groups in as many parts as it takes for each to fit one ask. A group is only taken apart when
    /// it doesn't fit alone.
    static func parts(of groups: [NoteGroup], fits: ([NoteGroup]) -> Bool) -> [[NoteGroup]] {
        var parts: [[NoteGroup]] = []
        var part: [NoteGroup] = []
        for group in groups {
            if fits(part + [group]) {
                part.append(group)
                continue
            }
            if !part.isEmpty {
                parts.append(part)
            }
            var piece = NoteGroup(title: group.title, notes: [])
            for note in group.notes {
                if !piece.notes.isEmpty, !fits([NoteGroup(title: group.title, notes: piece.notes + [note])]) {
                    parts.append([piece])
                    piece.notes = []
                }
                piece.notes.append(note)
            }
            part = [piece]
        }
        return part.isEmpty ? parts : parts + [part]
    }
}
