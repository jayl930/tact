import CryptoKit
import Foundation
import TactEngineKit

/// Writes Markdown exports, and refuses to silently overwrite a file the user edited.
public struct TranscriptExporter: Sendable {
    public enum Outcome: Equatable, Sendable {
        case written(path: String, hash: String)
        /// The file on disk is not what Tact last wrote. Ask before overwriting.
        case editedByUser(path: String)
    }

    public enum Failure: LocalizedError {
        case noFolder
        case missingFolder(String)

        public var errorDescription: String? {
            switch self {
            case .noFolder: "Add a folder first."
            case .missingFolder(let name): "Tact can't find the folder: \(name)"
            }
        }
    }

    public init() {}

    /// `taken`: files that belong to other transcripts, even ones moved away in Finder.
    /// `fileName` names a new file; an existing one keeps its name.
    public func export(
        markdown: String,
        recording: Recording,
        fileName: String,
        folder: URL?,
        taken: Set<String> = [],
        force: Bool = false
    ) throws -> Outcome {
        try write(markdown, over: recording.exportPath, hash: recording.exportHash, fileName: fileName, folder: folder,
                  taken: taken, force: force)
    }

    /// Writes over the file Tact wrote before, at `existing` with `hash`, or a new one named `fileName`.
    public func write(
        _ markdown: String,
        over existing: String?,
        hash: String?,
        fileName: String,
        folder: URL?,
        taken: Set<String> = [],
        force: Bool = false
    ) throws -> Outcome {
        let fileManager = FileManager.default
        let url: URL
        if let existing, fileManager.fileExists(atPath: existing) {
            url = URL(fileURLWithPath: existing)
            // A file that can't be read (not downloaded from iCloud, say) may hold edits: that throws.
            if !force, Self.hash(try Data(contentsOf: url)) != hash {
                return .editedByUser(path: existing)
            }
        } else {
            guard let folder else {
                throw Failure.noFolder
            }
            // Renamed or moved in Finder, or on a drive that is away. Making a new one would hide that.
            guard fileManager.fileExists(atPath: folder.path) else {
                throw Failure.missingFolder(folder.lastPathComponent)
            }
            url = FileNaming.unique(fileName, in: folder) { fileManager.fileExists(atPath: $0.path) || taken.contains($0.path) }
        }
        let data = Data(markdown.utf8)
        try data.write(to: url, options: .atomic)
        return .written(path: url.path, hash: Self.hash(data))
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
