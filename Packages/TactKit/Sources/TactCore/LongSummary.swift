import Foundation

/// Minutes of a meeting that is too long for a small model to read at once: notes of every 20 minutes,
/// one table of contents from their headings, each topic written from its notes, and an opening
/// paragraph at the end.
public enum LongSummary {
    /// Whether the timed transcript in `values` runs over 20 minutes.
    public static func isLong(_ values: [PluginValue: String]) -> Bool {
        guard let last = lines(in: values[.timedTranscript] ?? "").last else {
            return false
        }
        return last.end > pieceSeconds
    }

    /// A high guess at the tokens of a text: UTF-8 bytes / 3, rounded up.
    public static func tokens(_ text: String) -> Int {
        (text.utf8.count + 2) / 3
    }

    /// Every prompt it asks, answer included, fits in `context` tokens.
    public static func make(_ values: [PluginValue: String], extra: String, context: Int,
                            progress: @Sendable (SummaryStep?) -> Void, ask: ModelAsk) async -> Result<String, PluginFailure> {
        let prompts = LongSummaryPrompts(values, extra: extra, context: context)
        guard prompts.isPossible else {
            return .failure(.model(.tooLong))
        }
        let parts = pieces(of: lines(in: values[.timedTranscript] ?? ""), room: prompts.pieceRoom)
        do throws(PluginFailure) {
            let headings = try await takeNotes(parts, prompts, progress, ask)
            guard !headings.isEmpty else {
                return .success(try await nothing(prompts, progress, ask))
            }
            let topics = try await findTopics(headings, prompts, progress, ask)
            let contents = prompts.contents(topics.map(\.title))
            let sections = try await writeSections(topics, contents, prompts, progress, ask)
            let answer = try await reply(to: prompts.opening(contents: contents, sections: sections), .opening, progress, ask)
            guard let opener = Self.opener(in: answer, language: prompts.language) else {
                throw noSummary(answer)
            }
            return .success(([opener] + sections).joined(separator: "\n\n"))
        } catch {
            return .failure(error)
        }
    }
}

// MARK: - The steps

extension LongSummary {
    private static func result(of prompt: ModelPrompt, _ step: SummaryStep, _ progress: @Sendable (SummaryStep?) -> Void,
                               _ ask: ModelAsk) async -> Result<String, PluginFailure> {
        guard !Task.isCancelled else {
            return .failure(.network(""))
        }
        progress(step)
        return await ask(prompt).map(plain)
    }

    /// With `orNothing`, an answer that was cut off is "": half of one is no use, but the minutes can do without.
    private static func reply(to prompt: ModelPrompt, _ step: SummaryStep, _ progress: @Sendable (SummaryStep?) -> Void,
                              _ ask: ModelAsk, orNothing: Bool = false) async throws(PluginFailure) -> String {
        switch await result(of: prompt, step, progress, ask) {
        case .success(let answer): return answer
        case .failure(.model(.cutOff)) where orNothing: return ""
        case .failure(let failure): throw failure
        }
    }

    private static func noSummary(_ answer: String) -> PluginFailure {
        .noSummary(String(answer.prefix(2000)))
    }

    private static func nothing(_ prompts: LongSummaryPrompts, _ progress: @Sendable (SummaryStep?) -> Void,
                                _ ask: ModelAsk) async throws(PluginFailure) -> String {
        if let line = prompts.language.nothingToRecord {
            return line
        }
        let answer = try await reply(to: prompts.nothing(), .opening, progress, ask)
        guard !answer.isEmpty else {
            throw noSummary(answer)
        }
        return answer
    }

    private static func takeNotes(_ pieces: [String], _ prompts: LongSummaryPrompts, _ progress: @Sendable (SummaryStep?) -> Void,
                                  _ ask: ModelAsk) async throws(PluginFailure) -> [Heading] {
        var headings: [Heading] = []
        for (index, piece) in pieces.enumerated() {
            let number = index + 1
            let step = SummaryStep.notes(number, total: pieces.count)
            let earlier = headings.map(\.title)
            var answer = try await reply(to: prompts.notes(piece, number: number, of: pieces.count, earlier: earlier, again: false),
                                         step, progress, ask)
            var found = notes(in: answer, piece: number)
            if found == nil {
                answer = try await reply(to: prompts.notes(piece, number: number, of: pieces.count, earlier: earlier, again: true),
                                         step, progress, ask)
                found = notes(in: answer, piece: number)
            }
            guard let new = found else {
                throw noSummary(answer)
            }
            headings += new
        }
        return headings
    }

    /// The sections of the minutes, with their notes. A topic with many notes gets groups inside it.
    private static func findTopics(_ headings: [Heading], _ prompts: LongSummaryPrompts, _ progress: @Sendable (SummaryStep?) -> Void,
                                   _ ask: ModelAsk) async throws(PluginFailure) -> [Topic] {
        var outline = ""
        if headings.count > 1, let prompt = prompts.outline(headings) {
            // Without one, every heading is a section of its own.
            outline = try await reply(to: prompt, .outline, progress, ask, orNothing: true)
        }
        var topics: [Topic] = []
        for section in grouped(headings, by: outline) {
            let notes = section.headings.flatMap(\.notes)
            var groups = [NoteGroup(title: nil, notes: notes)]
            if notes.count > mostNotes, let prompt = prompts.split(section.title, notes) {
                // Without an answer, the notes stay one group.
                groups = split(notes, by: try await reply(to: prompt, .outline, progress, ask, orNothing: true))
            }
            topics.append(Topic(title: section.title, groups: groups))
        }
        return topics
    }

    private static func writeSections(_ topics: [Topic], _ contents: String, _ prompts: LongSummaryPrompts,
                                      _ progress: @Sendable (SummaryStep?) -> Void,
                                      _ ask: ModelAsk) async throws(PluginFailure) -> [String] {
        let names = topics.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
        let parts = zip(topics, names).map { topic, name in
            Self.parts(of: topic.groups) { prompts.canWrite($0, topic: name, contents: contents) }
        }
        let total = parts.reduce(0) { $0 + $1.count }
        var written = 0
        var sections: [String] = []
        for (index, topic) in topics.enumerated() {
            var bodies: [String] = []
            for (place, groups) in parts[index].enumerated() {
                written += 1
                let prompt = prompts.write(groups, topic: names[index], part: place + 1, of: parts[index].count, contents: contents)
                let longer = min(prompt.maxTokens * 2, prompts.room(after: prompt))
                let answer = try await write(prompt, longer: longer, .writing(written, total: total), progress, ask)
                let body = body(in: answer, number: index + 1, title: topic.title)
                guard !body.isEmpty else {
                    throw noSummary(answer)
                }
                bodies.append(body)
            }
            sections.append("## \(names[index])\n" + bodies.joined(separator: "\n\n"))
        }
        return sections
    }

    /// Asks once more, for an answer of up to `longer` tokens, when the first one was cut off.
    private static func write(_ prompt: ModelPrompt, longer: Int, _ step: SummaryStep, _ progress: @Sendable (SummaryStep?) -> Void,
                              _ ask: ModelAsk) async throws(PluginFailure) -> String {
        switch await result(of: prompt, step, progress, ask) {
        case .success(let answer):
            return answer
        case .failure(.model(.cutOff)) where longer > prompt.maxTokens:
            var again = prompt
            again.maxTokens = longer
            return try await reply(to: again, step, progress, ask)
        case .failure(let failure):
            throw failure
        }
    }
}

// MARK: - Pieces of the transcript

extension LongSummary {
    static let pieceSeconds = 20 * 60
    /// A last piece shorter than this has too little in it for notes of its own.
    static let shortSeconds = 5 * 60

    /// What one person says from `start` on, as it is in the transcript, time and name included.
    struct Line: Equatable, Sendable {
        var start: Int
        var text: String

        /// When it ends, guessed from its length: people say about 18 bytes a second, in Korean as in
        /// English. Someone who talks for an hour, as in a lecture, is one line with one time.
        var end: Int { start + text.utf8.count / 18 }
    }

    /// The lines of "[HH:MM:SS] Name: text". A line without a time belongs to the one before.
    static func lines(in transcript: String) -> [Line] {
        var lines: [Line] = []
        for text in transcript.split(whereSeparator: \.isNewline) {
            if let match = text.prefixMatch(of: /\[(\d+):(\d\d):(\d\d)\]/),
               let hours = Int(match.output.1), let minutes = Int(match.output.2), let seconds = Int(match.output.3) {
                lines.append(Line(start: hours * 3600 + minutes * 60 + seconds, text: String(text)))
            } else if text.contains(where: { !$0.isWhitespace }) {
                if lines.isEmpty {
                    lines.append(Line(start: 0, text: String(text)))
                } else {
                    lines[lines.count - 1].text += "\n\(text)"
                }
            }
        }
        return lines
    }

    /// The transcript in pieces of about 20 minutes, each of at most `room` tokens.
    static func pieces(of lines: [Line], room: Int) -> [String] {
        let most = room * 3
        func size(_ piece: [Line]) -> Int {
            piece.reduce(-1) { $0 + $1.text.utf8.count + 1 }
        }
        var pieces: [[Line]] = []
        var last = 0
        for line in lines.flatMap({ cut($0, to: most) }) {
            let longer = last + 1 + line.text.utf8.count
            if let first = pieces.last?.first, line.start - first.start < pieceSeconds, longer <= most {
                pieces[pieces.count - 1].append(line)
                last = longer
            } else {
                pieces.append([line])
                last = line.text.utf8.count
            }
        }
        if pieces.count > 1, let tail = pieces.last, let first = tail.first, let end = tail.last?.end, end - first.start < shortSeconds,
           size(pieces[pieces.count - 2]) + 1 + size(tail) <= most {
            pieces.removeLast()
            pieces[pieces.count - 1] += tail
        }
        return pieces.map { $0.map(\.text).joined(separator: "\n") }
    }

    /// A line of more than `most` bytes in parts, each with the time and name of the whole.
    static func cut(_ line: Line, to most: Int) -> [Line] {
        guard line.text.utf8.count > most else {
            return [line]
        }
        var head = ""
        if let match = line.text.prefixMatch(of: /\[\d+:\d\d:\d\d\] [^:\n]{1,80}:\s/), match.output.utf8.count * 2 < most {
            head = String(match.output)
        }
        var start = line.start
        return cut(String(line.text.dropFirst(head.count)), to: most - head.utf8.count).map { text in
            let part = Line(start: start, text: head + text)
            // Only a guess, to count the 20 minutes by. The time the model reads stays the real one.
            start = part.end
            return part
        }
    }

    /// A text in parts of at most `most` bytes: after a sentence if one ends in the second half, else
    /// at a space, else anywhere.
    static func cut(_ text: String, to most: Int) -> [String] {
        var parts: [String] = []
        var rest = Substring(text)
        while rest.utf8.count > most {
            var size = 0
            var end = rest.startIndex
            var space: String.Index?
            var sentence: String.Index?
            var before: Character = " "
            for character in rest {
                size += character.utf8.count
                guard size <= most else {
                    break
                }
                end = rest.index(after: end)
                if character.isWhitespace {
                    space = end
                }
                if "。？！".contains(character) || character.isWhitespace && ".?!…".contains(before) {
                    sentence = size * 2 > most ? end : sentence
                }
                before = character
            }
            if end == rest.startIndex {
                end = rest.index(after: end)
            }
            let place = sentence ?? space ?? end
            parts.append(rest[..<place].trimmingCharacters(in: .whitespacesAndNewlines))
            rest = rest[place...]
        }
        parts.append(rest.trimmingCharacters(in: .whitespacesAndNewlines))
        return parts.filter { !$0.isEmpty }
    }
}

// MARK: - Reading the notes

extension LongSummary {
    /// A heading of one piece, with its notes. Its id, "C2-1", is the piece's number and its own.
    struct Heading: Equatable, Sendable {
        var id: String
        var title: String
        var notes: [String]
    }

    /// A line of Markdown without its marks.
    struct MarkedLine {
        private(set) var hashes: Int
        private(set) var isBullet = false
        private(set) var isBold = false
        private(set) var number: Int?
        /// The line without "#" or bullet, and without the number and the bold marks around all of it.
        private(set) var text: String
        /// The same with its number: in a note, "3." can be part of what it says.
        private(set) var content: String

        init(_ line: String) {
            var rest = line.trimmingCharacters(in: .whitespaces)
            let marks = rest.prefix { $0 == "#" }.count
            hashes = marks
            rest = String(rest.dropFirst(marks))
            if marks == 0, let first = rest.first, "-•·–*".contains(first), !rest.hasPrefix("**") {
                isBullet = true
                rest.removeFirst()
            }
            rest = rest.trimmingCharacters(in: .whitespaces)
            content = rest
            if let inner = Self.insideBold(rest) {
                isBold = true
                rest = inner
            }
            // Not the "3." of "3.5".
            if let match = rest.prefixMatch(of: /(\d{1,3})[.)](?!\d)\s*/) {
                number = Int(match.output.1)
                rest = String(rest[match.range.upperBound...])
            }
            if let inner = Self.insideBold(rest) {
                isBold = true
                rest = inner
            }
            text = rest
        }

        /// What is in "**...**" or "**...**:", when that is all there is.
        private static func insideBold(_ text: String) -> String? {
            let marked = text.hasSuffix(":") ? String(text.dropLast()) : text
            guard marked.count > 4, marked.hasPrefix("**"), marked.hasSuffix("**") else {
                return nil
            }
            let inner = String(marked.dropFirst(2).dropLast(2))
            return inner.contains("**") ? nil : inner.trimmingCharacters(in: .whitespaces)
        }
    }

    /// The headings and notes in an answer. Empty when it says there is nothing to note; nil when it
    /// can't be read.
    static func notes(in answer: String, piece: Int) -> [Heading]? {
        let lines = answer.split(whereSeparator: \.isNewline).map { MarkedLine(String($0)) }.filter { !$0.text.isEmpty }
        var found: [Heading] = []
        var saysNothing = false
        for (index, line) in lines.enumerated() {
            let isTimed = untimed(line.text) != line.text
            let hasBullets = index + 1 < lines.count && lines[index + 1].isBullet
            let isNumbered = line.number != nil && !line.isBullet
            if isNone(line.text) {
                saysNothing = true
            } else if line.hashes > 0 || !isTimed && (line.isBold || isNumbered && hasBullets) {
                found.append(Heading(id: "", title: title(line.text), notes: []))
            } else if line.isBullet || isNumbered, !found.isEmpty {
                let note = (line.isBullet ? line.content : line.text).replacingOccurrences(of: "**", with: "")
                if note.contains(where: { $0.isLetter || $0.isNumber }) {
                    found[found.count - 1].notes.append(clipped(note, to: LongSummaryPrompts.noteTokens * 3))
                }
            }
        }
        found.removeAll { $0.notes.isEmpty || $0.title.isEmpty }
        guard !found.isEmpty else {
            return saysNothing ? [] : nil
        }
        return found.enumerated().map { place, heading in
            Heading(id: "C\(piece)-\(place + 1)", title: heading.title, notes: heading.notes)
        }
    }

    /// The word a model answers with when a piece has nothing to note.
    private static func isNone(_ text: String) -> Bool {
        let word = text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)).lowercased()
        return ["none", "없음", "메모 없음", "no notes"].contains(word)
    }

    private static func title(_ text: String) -> String {
        let title = text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " \t*#\"“”:："))
        return clipped(title, to: LongSummaryPrompts.titleTokens * 3)
    }

    /// A note without the time at its end.
    static func untimed(_ note: String) -> String {
        guard let match = note.firstMatch(of: /\s*\[\d{1,2}:\d\d[^\]]*\]\s*\.?$/) else {
            return note
        }
        return String(note[..<match.range.lowerBound])
    }
}

// MARK: - Grouping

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
            let matches = marked.text.matches(of: /C\d+-\d+/)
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
            guard marked.number != nil, let colon = marked.text.lastIndex(where: { ":：".contains($0) }) else {
                continue
            }
            // "3, 5~8 (5 notes)": a range counts as every number in it, a remark as none.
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

// MARK: - Reading what was written

extension LongSummary {
    /// An answer without what some models put around it: their thinking, and a code fence.
    static func plain(_ answer: String) -> String {
        let text = answer.replacing(#/(?s)<think>.*?</think>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("```") else {
            return text
        }
        var lines = text.components(separatedBy: "\n").dropFirst()
        if lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
            lines = lines.dropLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A section without the heading the model gave it: Tact writes that itself. Headings further down
    /// become smaller than a section's.
    static func body(in answer: String, number: Int, title: String) -> String {
        var lines = answer.components(separatedBy: "\n")
        let filled = lines.indices.filter { !MarkedLine(lines[$0]).text.isEmpty }.prefix(2)
        if let first = filled.first, let second = filled.last {
            let (top, next) = (MarkedLine(lines[first]), MarkedLine(lines[second]))
            if second != first, (1...2).contains(next.hashes), self.title(next.text) == title {
                // Something like "Here is the section:" came before it.
                lines.removeFirst(second + 1)
            } else if (1...2).contains(top.hashes) || top.hashes > 0 && top.number == number
                        || !top.isBullet && self.title(top.text) == title {
                lines.removeFirst(first + 1)
            }
        }
        return joined(lines)
    }

    /// The opening paragraph under its heading. Nil when there is none.
    static func opener(in answer: String, language: LongSummaryPrompts.Language) -> String? {
        var lines = answer.components(separatedBy: "\n")
        let filled = lines.indices.filter { !MarkedLine(lines[$0]).text.isEmpty }.prefix(2)
        // The heading may come after something like "Here it is:". One with a number is a section's.
        let start = filled.first { (1...2).contains(MarkedLine(lines[$0]).hashes) && MarkedLine(lines[$0]).number == nil } ?? filled.first
        guard let start else {
            return nil
        }
        let first = MarkedLine(lines[start])
        let isOurs = language.openingHeading.map { title(first.text) == $0 }
        let isHeading = first.hashes > 0 || isOurs ?? (first.isBold && first.text.count < 60)
        lines.removeFirst(start + (isHeading ? 1 : 0))
        var heading = isHeading ? title(first.text) : nil
        if let ours = language.openingHeading {
            if isHeading, first.text.hasPrefix(ours), first.text.count > ours.count + 10 {
                // The paragraph itself was written as the heading.
                lines.insert(first.text, at: 0)
            }
            heading = ours
        }
        // A model that goes on copies the sections, which are there already.
        if let copy = lines.firstIndex(where: { (1...2).contains(MarkedLine($0).hashes) && MarkedLine($0).number != nil }) {
            lines.removeSubrange(copy...)
        }
        let text = joined(lines)
        guard !text.isEmpty else {
            return nil
        }
        return heading.map { "## \($0)\n\(text)" } ?? text
    }

    private static func joined(_ lines: [String]) -> String {
        lines.map { line -> String in
            guard line.hasPrefix("# ") || line.hasPrefix("## ") else {
                return line
            }
            return "###" + String(line.drop { $0 == "#" })
        }
        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
