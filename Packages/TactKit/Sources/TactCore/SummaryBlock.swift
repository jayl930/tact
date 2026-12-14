import Foundation

/// One line of a summary, as the app shows it. Plugins answer in Markdown of every kind, so this
/// reads the common shapes (titles, lists, plain lines) and leaves the rest as it was written.
public enum SummaryBlock: Equatable, Sendable {
    /// A title, 1 the largest.
    case heading(Int, String)
    /// An entry of a list: "•" or "1.", and how deep it sits.
    case item(marker: String, depth: Int, text: String)
    case text(String)
    /// Room between two parts.
    case gap

    public static func parse(_ markdown: String) -> [SummaryBlock] {
        var blocks: [SummaryBlock] = []
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // The fence of a code block is not shown; what is inside stays as lines.
            if trimmed.hasPrefix("```") {
                continue
            }
            if trimmed.isEmpty || isRule(trimmed) {
                if blocks.last != .gap, !blocks.isEmpty {
                    blocks.append(.gap)
                }
                continue
            }
            let depth = line.prefix { $0 == " " }.count / 2
            if let heading = heading(trimmed) {
                blocks.append(heading)
            } else if let item = item(trimmed, depth: depth) {
                blocks.append(item)
            } else {
                blocks.append(.text(trimmed))
            }
        }
        if blocks.last == .gap {
            blocks.removeLast()
        }
        return blocks
    }

    /// "---", "***", "___".
    private static func isRule(_ line: String) -> Bool {
        line.count >= 3 && ["-", "*", "_"].contains { mark in line.allSatisfy { String($0) == mark } }
    }

    /// "## Decisions", also with "##" after it.
    private static func heading(_ line: String) -> SummaryBlock? {
        let level = line.prefix { $0 == "#" }.count
        let rest = line.dropFirst(level)
        guard (1...6).contains(level), rest.first == " " else {
            return nil
        }
        var title = rest.trimmingCharacters(in: .whitespaces)
        while title.hasSuffix("#") {
            title.removeLast()
        }
        return .heading(level, title.trimmingCharacters(in: .whitespaces))
    }

    /// "- text", "* text", "+ text", "1. text", "2) text".
    private static func item(_ line: String, depth: Int) -> SummaryBlock? {
        if let first = line.first, "-*+".contains(first), line.dropFirst().first == " " {
            return .item(marker: "•", depth: depth, text: line.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        let rest = line.dropFirst(digits.count)
        guard !digits.isEmpty, digits.count <= 3, let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else {
            return nil
        }
        return .item(marker: "\(digits).", depth: depth, text: rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }
}
