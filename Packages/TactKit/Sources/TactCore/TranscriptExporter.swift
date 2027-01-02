import CryptoKit
import Foundation
import TactEngineKit

/// Writes Markdown exports. Tact writes a file only where it left it, as it left it: one that was
/// edited, renamed or moved outside Tact is left alone, and one that is gone is not made again.
public struct TranscriptExporter: Sendable {
    public enum Outcome: Equatable, Sendable {
        case written(path: String, hash: String)
        /// The file is not as Tact left it, or not where. Tact only points to it, at `path`.
        case leftAlone(path: String)
        /// The file Tact wrote can't be found. Nothing is written until the user saves it again.
        case missing
        /// It has no folder: it is kept in Tact only.
        case inTact
    }

    public enum Failure: LocalizedError {
        case missingFolder(String)
        /// The file is in iCloud and not on this Mac, so it can't be told whether someone edited it.
        case onlyInCloud

        public var errorDescription: String? {
            switch self {
            case .missingFolder(let name): "Tact can't find the folder: \(name)"
            case .onlyInCloud: "The file is still downloading from iCloud."
            }
        }
    }

    /// Tests, which have no iCloud, say it themselves.
    private let isOnlyInCloud: @Sendable (String) -> Bool
    /// Whether the folder at this path is there: it isn't while its drive is away. Tests, which have no drives, say
    /// that themselves too.
    let isThere: @Sendable (String) -> Bool

    public init() {
        self.init(isOnlyInCloud: FileFinder.isOnlyInCloud)
    }

    init(
        isOnlyInCloud: @escaping @Sendable (String) -> Bool = FileFinder.isOnlyInCloud,
        isThere: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.isOnlyInCloud = isOnlyInCloud
        self.isThere = isThere
    }

    /// `taken`: files that belong to other transcripts, even ones moved away in Finder. Asked for only
    /// when a new file needs a name: it goes through the whole library.
    /// `fileName` names a new file; an existing one keeps its name.
    public func export(
        markdown: String,
        recording: Recording,
        fileName: String,
        folder: URL?,
        taken: @autoclosure () -> Set<String> = []
    ) throws -> Outcome {
        try write(Self.marked(markdown, FileKind.transcript.mark(recording.id)), over: recording.exportPath, hash: recording.exportHash,
                  bookmark: recording.exportBookmark, fileName: fileName, folder: folder, taken: taken())
    }

    /// Writes over the file Tact wrote before, at `existing` with `hash`, or a new one named `fileName`
    /// when there was none and it has a folder.
    public func write(
        _ markdown: String,
        over existing: String?,
        hash: String?,
        bookmark: Data? = nil,
        fileName: String,
        folder: URL?,
        taken: @autoclosure () -> Set<String> = []
    ) throws -> Outcome {
        let fileManager = FileManager.default
        let url: URL
        if let existing {
            guard let found = FileFinder.follow(path: existing, bookmark: bookmark) else {
                return .missing
            }
            guard found.path == existing, let hash else {
                return .leftAlone(path: found.path)
            }
            // Still Tact's as far as it is known: it is written once it is here.
            guard !isOnlyInCloud(existing) else {
                FileFinder.download(existing)
                throw Failure.onlyInCloud
            }
            // A file that can't be read may hold edits too.
            guard Self.owns(existing, hash: hash) else {
                return .leftAlone(path: found.path)
            }
            url = found
        } else {
            guard let folder else {
                return .inTact
            }
            // Renamed or moved in Finder, or on a drive that is away. Making a new one would hide that.
            guard isThere(folder.path) else {
                throw Failure.missingFolder(folder.lastPathComponent)
            }
            let taken = taken()
            url = FileNaming.unique(fileName, in: folder) { fileManager.fileExists(atPath: $0.path) || taken.contains($0.path) }
        }
        let data = Data(markdown.utf8)
        try data.write(to: url, options: .atomic)
        return .written(path: url.path, hash: Self.hash(data))
    }

    /// The Markdown with the hidden line at its end, after a blank line so it is a block of its own.
    public static func marked(_ markdown: String, _ mark: String) -> String {
        (markdown.hasSuffix("\n") ? markdown : markdown + "\n") + "\n" + mark + "\n"
    }

    /// The file at `path` is just as Tact wrote it. One that is only in iCloud isn't read, which would wait for
    /// its download: nobody knows then, so it counts as someone else's until it is here.
    public static func owns(_ path: String?, hash: String?) -> Bool {
        guard let path, let hash, !FileFinder.isOnlyInCloud(path), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        return Self.hash(data) == hash
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
