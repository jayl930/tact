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

    /// A high guess at the tokens of a text. A digit or a punctuation mark is one of its own, which is most of
    /// "[00:12:34]"; of the rest, three UTF-8 bytes are one, in Korean as in English.
    public static func tokens(_ text: String) -> Int {
        (thirds(text) + 2) / 3
    }

    /// The same guess in thirds of a token, before it is rounded up. Of two texts together it is the sum of both.
    static func thirds(_ text: some StringProtocol) -> Int {
        text.utf8.reduce(0) { $0 + (isMark($1) ? 3 : 1) }
    }

    /// A digit, or a mark of ASCII. The marks outside it, such as "…", have three bytes, so they count as one token
    /// anyway.
    private static func isMark(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "!")...UInt8(ascii: "@"), UInt8(ascii: "[")...UInt8(ascii: "`"), UInt8(ascii: "{")...UInt8(ascii: "~"): true
        default: false
        }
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
            let asks = [false, true].map { prompts.opening(contents: contents, sections: sections, again: $0) }
            let opener = try await firstUse(of: asks, .opening, progress, ask) { Self.opener(in: $0, language: prompts.language) }
            // Without an opening they are the minutes all the same.
            return .success(([opener].compactMap(\.self) + sections).joined(separator: "\n\n"))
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

    /// With `orNothing`, an answer that was cut off or has nothing in it is "": half of one is no use, but the
    /// minutes can do without.
    private static func reply(to prompt: ModelPrompt, _ step: SummaryStep, _ progress: @Sendable (SummaryStep?) -> Void,
                              _ ask: ModelAsk, orNothing: Bool = false) async throws(PluginFailure) -> String {
        switch await result(of: prompt, step, progress, ask) {
        case .success(let answer): return answer
        case .failure(.model(.cutOff)) where orNothing, .failure(.noSummary) where orNothing: return ""
        case .failure(let failure): throw failure
        }
    }

    /// What `read` makes of the first answer it can use, asking one prompt after the other. Nil when there is none:
    /// the model's own bad answers don't end a summary whose other parts are done, as any other failure does.
    private static func firstUse(of prompts: [ModelPrompt], _ step: SummaryStep, _ progress: @Sendable (SummaryStep?) -> Void,
                                 _ ask: ModelAsk, read: (String) -> String?) async throws(PluginFailure) -> String? {
        for prompt in prompts {
            let answer = try await reply(to: prompt, step, progress, ask, orNothing: true)
            if let found = read(answer) {
                return found
            }
        }
        return nil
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

    /// The headings of every piece, in order. A piece with more to note than an answer holds, or that is too long
    /// after all, would end the same way each time it is asked: its halves are asked for instead.
    private static func takeNotes(_ pieces: [String], _ prompts: LongSummaryPrompts, _ progress: @Sendable (SummaryStep?) -> Void,
                                  _ ask: ModelAsk) async throws(PluginFailure) -> [Heading] {
        var headings: [Heading] = []
        var left = pieces
        var done = 0
        while let piece = left.first {
            left.removeFirst()
            let place = PiecePlace(number: done + 1, count: done + 1 + left.count, earlier: headings.map(\.title))
            do throws(PluginFailure) {
                let found = try await notes(of: piece, place, prompts, progress, ask)
                headings += found
                done += 1
            } catch {
                guard error == .model(.cutOff) || error == .model(.tooLong), let two = halves(of: piece) else {
                    throw error
                }
                left.insert(contentsOf: two, at: 0)
            }
        }
        return headings
    }

    /// Where a piece is in the meeting, and the headings there were before it.
    private struct PiecePlace {
        var number: Int
        var count: Int
        var earlier: [String]
    }

    /// The notes of one piece. Asked for once more when the answer can't be read.
    private static func notes(of piece: String, _ place: PiecePlace, _ prompts: LongSummaryPrompts,
                              _ progress: @Sendable (SummaryStep?) -> Void, _ ask: ModelAsk) async throws(PluginFailure) -> [Heading] {
        var unreadable = PluginFailure.noSummary("")
        for again in [false, true] {
            let prompt = prompts.notes(piece, number: place.number, of: place.count, earlier: place.earlier, again: again)
            switch await result(of: prompt, .notes(place.number, total: place.count), progress, ask) {
            case .success(let answer):
                if let found = notes(in: answer, piece: place.number) {
                    return found
                }
                unreadable = noSummary(answer)
            case .failure(.noSummary(let answer)):
                unreadable = .noSummary(answer)
            case .failure(let failure):
                throw failure
            }
        }
        throw unreadable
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
                var longer = prompt
                longer.maxTokens = min(prompt.maxTokens * 2, prompts.room(after: prompt))
                let text = try await firstUse(of: [prompt, longer], .writing(written, total: total), progress, ask) { answer in
                    let body = Self.body(in: answer, number: index + 1, title: topic.title)
                    return body.isEmpty ? nil : body
                }
                bodies.append(text ?? listed(groups))
            }
            sections.append("## \(names[index])\n" + bodies.joined(separator: "\n\n"))
        }
        return sections
    }

    /// The notes as they are, where the model wrote nothing from them.
    private static func listed(_ groups: [NoteGroup]) -> String {
        groups.map { group in
            let notes = group.notes.map { "- " + untimed($0) }.joined(separator: "\n")
            return group.title.map { "**\($0)**\n" + notes } ?? notes
        }
        .joined(separator: "\n\n")
    }
}

// MARK: - Pieces of the transcript

extension LongSummary {
    static let pieceSeconds = 20 * 60
    /// A last piece shorter than this has too little in it for notes of its own.
    static let shortSeconds = 5 * 60
    /// The tokens of a piece that isn't cut in two any more: a minute or two of talk.
    static let smallestPiece = 500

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
            piece.reduce(-1) { $0 + thirds($1.text) + 1 }
        }
        var pieces: [[Line]] = []
        var last = 0
        for line in lines.flatMap({ cut($0, to: most) }) {
            let longer = last + 1 + thirds(line.text)
            if let first = pieces.last?.first, line.start - first.start < pieceSeconds, longer <= most {
                pieces[pieces.count - 1].append(line)
                last = longer
            } else {
                pieces.append([line])
                last = thirds(line.text)
            }
        }
        if pieces.count > 1, let tail = pieces.last, let first = tail.first, let end = tail.last?.end, end - first.start < shortSeconds,
           size(pieces[pieces.count - 2]) + 1 + size(tail) <= most {
            pieces.removeLast()
            pieces[pieces.count - 1] += tail
        }
        return pieces.map { $0.map(\.text).joined(separator: "\n") }
    }

    /// A piece in two, at the line nearest its middle. Nil for one so small that more to note than an answer holds
    /// is the model's doing, which writes on without end.
    static func halves(of piece: String) -> [String]? {
        let size = thirds(piece)
        guard size > smallestPiece * 3 else {
            return nil
        }
        // Of someone who talks for most of it, the line is cut first.
        let parts = lines(in: piece).flatMap { cut($0, to: size / 2) }.map(\.text)
        guard parts.count > 1 else {
            return nil
        }
        var middle = 1
        var (before, nearest) = (0, Int.max)
        for index in 1..<parts.count {
            before += thirds(parts[index - 1]) + 1
            if abs(before * 2 - size) < nearest {
                nearest = abs(before * 2 - size)
                middle = index
            }
        }
        return [parts[..<middle], parts[middle...]].map { $0.joined(separator: "\n") }
    }

    /// A line of more than `most` thirds of a token in parts, each with the time and name of the whole.
    static func cut(_ line: Line, to most: Int) -> [Line] {
        guard thirds(line.text) > most else {
            return [line]
        }
        var head = ""
        if let match = line.text.prefixMatch(of: /\[\d+:\d\d:\d\d\] [^:\n]{1,80}:\s/), thirds(match.output) * 2 < most {
            head = String(match.output)
        }
        var start = line.start
        return cut(String(line.text.dropFirst(head.count)), to: most - thirds(head)).map { text in
            let part = Line(start: start, text: head + text)
            // Only a guess, to count the 20 minutes by. The time the model reads stays the real one.
            start = part.end
            return part
        }
    }

    /// A text in parts of at most `most` thirds of a token: after a sentence if one ends in the second half, else
    /// at a space, else anywhere.
    static func cut(_ text: String, to most: Int) -> [String] {
        var parts: [String] = []
        var rest = Substring(text)
        while thirds(rest) > most {
            var size = 0
            var end = rest.startIndex
            var space: String.Index?
            var sentence: String.Index?
            var before: Character = " "
            for character in rest {
                size += thirds(String(character))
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

        /// It ends in a time, as a note does.
        var isTimed: Bool { LongSummary.untimed(text) != text }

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

    /// The headings and notes in an answer. Every line under a heading is a note, so nothing the model wrote
    /// down gets lost. Empty when it says there is nothing to note; nil when it can't be read.
    static func notes(in answer: String, piece: Int) -> [Heading]? {
        let lines = answer.split(whereSeparator: \.isNewline).map { MarkedLine(String($0)) }.filter { !$0.text.isEmpty }
        var found: [Heading] = []
        // Notes above the first heading go under it. Something like "Here are the notes:" is none.
        var early: [String] = []
        var saysNothing = false
        for (index, line) in lines.enumerated() {
            if isNone(line.text) {
                saysNothing = true
            } else if isHeading(line, before: lines[(index + 1)...]) {
                found.append(Heading(id: "", title: title(line.text), notes: []))
            } else if let note = note(line) {
                if !found.isEmpty {
                    found[found.count - 1].notes.append(note)
                } else if line.isBullet || line.number != nil || line.isTimed {
                    early.append(note)
                }
            }
        }
        found.removeAll { $0.notes.isEmpty }
        guard !found.isEmpty else {
            return saysNothing ? [] : nil
        }
        found[0].notes.insert(contentsOf: early, at: 0)
        return found.enumerated().map { place, heading in
            Heading(id: "C\(piece)-\(place + 1)", title: heading.title, notes: heading.notes)
        }
    }

    /// Whether a line is a heading, by the ones after it too. Without "#" only a short one with notes under it is:
    /// some models number their notes, or write one in bold throughout.
    private static func isHeading(_ line: MarkedLine, before rest: ArraySlice<MarkedLine>) -> Bool {
        guard !title(line.text).isEmpty else {
            return false
        }
        if line.hashes > 0 {
            // With a time and nothing under it, it is a note.
            return !line.isTimed || rest.first?.hashes == 0
        }
        guard !line.isTimed, line.text.count < 60 else {
            return false
        }
        if line.isBold {
            let isSentence = line.isBullet && line.text.last.map { ".?!。？！".contains($0) } == true
            let under = rest.prefix { $0.hashes == 0 && (!$0.isBold || $0.isTimed) }
            return !isSentence && under.contains { $0.isBullet || $0.number != nil || $0.isTimed }
        }
        return line.number != nil && !line.isBullet && rest.first?.isBullet == true
    }

    /// What a line says, as a note. Nil for one without words, such as "---".
    private static func note(_ line: MarkedLine) -> String? {
        let note = (line.isBullet ? line.content : line.text).replacingOccurrences(of: "**", with: "")
        guard note.contains(where: { $0.isLetter || $0.isNumber }) else {
            return nil
        }
        return clipped(note, to: LongSummaryPrompts.noteTokens * 3)
    }

    /// The word a model answers with when a piece has nothing to note.
    private static func isNone(_ text: String) -> Bool {
        let word = text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)).lowercased()
        return ["none", "없음", "메모 없음", "no notes"].contains(word)
    }

    static func title(_ text: String) -> String {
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
        // A model that goes on writes the next section too, without its notes. Numbers of a section's own start at 1.
        let next = lines.firstIndex { (1...2).contains(MarkedLine($0).hashes) && MarkedLine($0).number != nil }
        if let next, MarkedLine(lines[next]).number == number + 1 {
            lines.removeSubrange(next...)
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
