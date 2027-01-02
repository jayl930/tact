import Foundation

/// Which folders are away, for one run through the files that couldn't be written before. Many notes share a folder, and
/// one answer does for all of them. Each call for such a run starts with a new one of these, as a drive may be back by then.
struct AwayFolders {
    private let isThere: @Sendable (String) -> Bool
    private var answers: [String: Bool] = [:]

    init(_ exporter: TranscriptExporter) {
        isThere = exporter.isThere
    }

    /// Whether the folder at `path` is away. Without one there is nothing to wait for.
    mutating func contains(_ path: String?) -> Bool {
        guard let path else {
            return false
        }
        if let known = answers[path] {
            return known
        }
        let isAway = !isThere(path)
        answers[path] = isAway
        return isAway
    }
}
