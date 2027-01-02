import Foundation

/// What tells an echo in the text. Times are in seconds.
/// The counts and times were chosen on echoes that were made up, with words left out and heard wrong. None of them
/// is at an edge: a little more or less changes little. Real recordings still have to confirm them.
enum EchoMeasure {
    // MARK: Letter by letter, where both lines have word times

    /// How much sooner than it was played a letter may seem to be heard: word times are only so exact.
    static let early = 0.2
    /// How much later a letter can be heard. The sound goes through the speakers, which take their time when they
    /// are wireless, and through the room.
    static let late = 0.6
    /// A letter takes no longer than this to say. What is left until the next word is a pause.
    static let longestLetter = 0.25
    /// What a letter counts that is the same as the one played then. One of Korean is a whole syllable, and
    /// seldom the same by chance.
    static let syllable = 2
    static let letter = 1
    /// What a letter takes away that is another one, or that only one of the two lines has.
    static let miss = 1
    /// A line has an echo when its letters count more than this. Five syllables in a row do, or ten letters of
    /// English: fewer can be someone in the room saying the same "네".
    static let proof = 9
    /// What each further stretch has to count more than, in a line that has one.
    static let proofAgain = 3
    /// How far from where theirs was a word can begin and end, and still be that word heard wrong.
    static let misplaced = 0.15

    // MARK: Line by line

    /// A line with fewer letters than this is an echo only when most of it was said at the same moment.
    static let shortLine = 8
    /// How much alike two lines are when they are the same words, see `EchoFilter.similarity`.
    static let alike = 0.6
    /// How much of a line is in a longer one when it is a part of that, see `EchoFilter.share`.
    static let contained = 0.8
    /// A line that goes on for this long where the other side is silent has more than an echo in it.
    static let goesOn = 3.0
}

/// Finds the words of a mic line that are the other side's, heard through the speakers.
/// An echo is what was played, letter by letter and in its order, each letter a moment after it was played. So a
/// line is laid beside the letters played just before, and where enough of them agree it is an echo. An answer
/// right behind it, words said over it, and the other side's own words said back to them have nothing at that
/// moment to agree with.
struct EchoAlignment: Sendable {
    /// Lines without word times aren't in it.
    private let played: SpokenLetters

    init(_ system: [Utterance]) {
        var played = SpokenLetters()
        for line in system {
            played.add(line)
        }
        // By time, to find the near ones. One line of a track ends before the next begins.
        played.letters.sort { $0.time < $1.time }
        self.played = played
    }

    /// The line without what it only heard from the speakers. Nil when that is all of it. Without word times it
    /// stays as it is.
    func whatIsLeft(of line: Utterance) -> Utterance? {
        var heard = SpokenLetters()
        guard let words = heard.add(line), let starts = line.wordStarts else {
            return line
        }
        let isEcho = echoes(in: heard)
        let kept = words.indices.filter { !isEcho[$0] }
        guard kept.count < words.count else {
            return line
        }
        guard let first = kept.first, let last = kept.last, kept.contains(where: { !EchoFilter.letters(words[$0]).isEmpty }) else {
            return nil
        }
        return Utterance(
            start: starts[first],
            end: last == words.count - 1 ? line.end : starts[last + 1],
            text: kept.map { words[$0] }.joined(separator: " "),
            wordStarts: kept.map { starts[$0] }
        )
    }

    /// For each word, whether it is an echo.
    private func echoes(in heard: SpokenLetters) -> [Bool] {
        var table = EchoTable(played: played)
        heard.letters.forEach { table.add($0) }
        var found = [Found](repeating: Found(), count: heard.words.count)
        for (letter, source) in zip(heard.letters, table.sources()) {
            found[letter.word].add(letter, source: source.map { played.letters[$0] })
        }
        let taken = Set(found.filter(\.isEcho).flatMap(\.words))
        return found.indices.map { index in
            if found[index].isEcho {
                return true
            }
            // Between words of an echo, where one of theirs is missing: that one, heard as another. Of two in a
            // row it is likelier that someone spoke.
            let around = [index - 1, index + 1].filter { found.indices.contains($0) }
            guard !around.isEmpty, around.allSatisfy({ found[$0].isEcho }) else {
                return false
            }
            let delays = around.flatMap { found[$0].delays }.sorted()
            return isMissing(heard.words[index], delay: delays[delays.count / 2], taken: taken)
        }
    }

    /// Whether there are words of theirs in the same place, `delay` before, that came out nowhere else.
    private func isMissing(_ word: SpokenLetters.Word, delay: Double, taken: Set<Int>) -> Bool {
        let start = word.start - delay, end = word.end - delay
        let near = played.range(from: start - EchoMeasure.misplaced, to: start + EchoMeasure.misplaced)
        return Set(played.letters[near].map(\.word)).contains { first in
            guard abs(played.words[first].start - start) <= EchoMeasure.misplaced else {
                return false
            }
            var index = first
            while index < played.words.count, !taken.contains(index), played.words[index].start < end + EchoMeasure.misplaced {
                if abs(played.words[index].end - end) <= EchoMeasure.misplaced {
                    return true
                }
                index += 1
            }
            return false
        }
    }

    /// What was found out about one word of the line.
    private struct Found {
        private var worth = 0
        /// How long after it was played each letter was heard that is the same.
        private(set) var delays: [Double] = []
        /// The words it is the echo of.
        private(set) var words: [Int] = []

        /// A word speaks for itself: one of other letters in the middle of an echo isn't a part of it yet.
        var isEcho: Bool { worth > 0 }

        mutating func add(_ letter: SpokenLetters.Letter, source: SpokenLetters.Letter?) {
            guard let source, source.character == letter.character else {
                worth -= EchoMeasure.miss
                return
            }
            worth += letter.worth
            delays.append(letter.time - source.time)
            words.append(source.word)
        }
    }
}

/// What was said, by the letter.
struct SpokenLetters: Sendable {
    struct Word: Sendable {
        var start: Double
        var end: Double
    }

    struct Letter: Sendable {
        var character: Character
        var time: Double
        /// An index into `words`.
        var word: Int

        var worth: Int { character.isASCII ? EchoMeasure.letter : EchoMeasure.syllable }
    }

    private(set) var words: [Word] = []
    var letters: [Letter] = []

    /// Returns the line's words, or nil when it has no times for them. The letters of a word share its time.
    @discardableResult
    mutating func add(_ line: Utterance) -> [String]? {
        let texts = line.text.split(separator: " ").map(String.init)
        guard let starts = line.wordStarts, starts.count == texts.count else {
            return nil
        }
        for (index, text) in texts.enumerated() {
            let characters = EchoFilter.letters(text)
            let start = starts[index]
            let next = index + 1 < starts.count ? starts[index + 1] : line.end
            let longest = Double(max(characters.count, 1)) * EchoMeasure.longestLetter
            let length = max(0, min(next - start, longest))
            for (place, character) in characters.enumerated() {
                let time = start + length * Double(place) / Double(characters.count)
                letters.append(Letter(character: character, time: time, word: words.count))
            }
            words.append(Word(start: start, end: start + length))
        }
        return texts
    }

    /// The letters said between two times. They have to be in order.
    func range(from start: Double, to end: Double) -> Range<Int> {
        let first = count { $0 < start }
        return first..<max(first, count { $0 <= end })
    }

    /// How many letters from the first on have a time like this.
    private func count(where isEarly: (Double) -> Bool) -> Int {
        var low = 0, high = letters.count
        while low < high {
            let middle = (low + high) / 2
            if isEarly(letters[middle].time) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}

/// The best way to lay a line beside what was played. A letter lies on one that was played just before it, the
/// same or another, or has none. What counts is the sum over the line, so a stretch of an echo is one only when
/// it is worth more than its proof, and someone's own words in between cost nothing.
private struct EchoTable {
    private enum Step {
        /// A stretch begins with this letter: the first one of the line, or a further one.
        case begins, beginsAgain
        /// Both letters, of the line and of what was played, come after the last ones.
        case both
        /// Only the line goes on, or only what was played.
        case heard, played
    }

    private struct Cell {
        var worth: Int
        var step: Step
    }

    /// A letter of the line with every letter it can lie on.
    private struct Row {
        var near: Range<Int>
        var cells: [Cell?] = []
        /// The most the line counts up to here, once it has an echo.
        var best: Int?
        /// The letter played that an echo ends on here, if that is the best.
        var last: Int?

        subscript(_ index: Int) -> Cell? {
            let place = index - near.lowerBound
            return cells.indices.contains(place) ? cells[place] : nil
        }
    }

    private let played: SpokenLetters
    private var rows: [Row] = []

    init(played: SpokenLetters) {
        self.played = played
    }

    mutating func add(_ letter: SpokenLetters.Letter) {
        let before = rows.last
        var row = Row(near: played.range(from: letter.time - EchoMeasure.late, to: letter.time + EchoMeasure.early))
        row.best = before?.best
        row.cells.reserveCapacity(row.near.count)
        for index in row.near {
            let cell = cell(of: letter, on: index, before: before, left: row[index - 1])
            row.cells.append(cell)
            guard let worth = cell?.worth else {
                continue
            }
            if let best = row.best, best >= worth {
                continue
            }
            row.best = worth
            row.last = index
        }
        rows.append(row)
    }

    /// `left`: the same letter on the one played before.
    private func cell(of letter: SpokenLetters.Letter, on index: Int, before: Row?, left: Cell?) -> Cell? {
        var best: Cell?
        func offer(_ worth: Int, _ step: Step) {
            if let best, best.worth >= worth {
                return
            }
            best = Cell(worth: worth, step: step)
        }
        let isSame = played.letters[index].character == letter.character
        let gain: Int = isSame ? letter.worth : -EchoMeasure.miss
        if let last = before?[index - 1] {
            offer(last.worth + gain, .both)
        }
        if isSame {
            if let stretch = before?.best {
                offer(stretch - EchoMeasure.proofAgain + gain, .beginsAgain)
            }
            offer(gain - EchoMeasure.proof, .begins)
        }
        if let last = before?[index] {
            offer(last.worth - EchoMeasure.miss, .heard)
        }
        if let left {
            offer(left.worth - EchoMeasure.miss, .played)
        }
        return best
    }

    /// For each letter of the line, the one played that it lies on. Nil where it is no echo.
    func sources() -> [Int?] {
        var sources = [Int?](repeating: nil, count: rows.count)
        guard let best = rows.last?.best, best > 0 else {
            return sources
        }
        var row = rows.count - 1
        /// Where it goes on, inside a stretch.
        var next: Int?
        while row >= 0 {
            // Between two stretches: back to where the one before ends.
            guard let index = next ?? rows[row].last, let step = rows[row][index]?.step else {
                row -= 1
                continue
            }
            switch step {
            case .heard:
                next = index
                row -= 1
            case .played:
                next = index - 1
            case .both:
                sources[row] = index
                next = index - 1
                row -= 1
            case .beginsAgain:
                sources[row] = index
                next = nil
                row -= 1
            case .begins:
                sources[row] = index
                return sources
            }
        }
        return sources
    }
}
