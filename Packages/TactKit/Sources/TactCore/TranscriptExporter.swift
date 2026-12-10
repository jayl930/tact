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

    public init() {}

    public func export(markdown: String, recording: Recording, folder: URL, force: Bool = false) throws -> Outcome {
        let fileManager = FileManager.default
        let url: URL
        if let existing = recording.exportPath, fileManager.fileExists(atPath: existing) {
            url = URL(fileURLWithPath: existing)
            if !force, let onDisk = try? Data(contentsOf: url), Self.hash(onDisk) != recording.exportHash {
                return .editedByUser(path: existing)
            }
        } else {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = FileNaming.fileName(title: recording.title, date: recording.startedAt)
            url = FileNaming.unique(name, in: folder) { fileManager.fileExists(atPath: $0.path) }
        }
        let data = Data(markdown.utf8)
        try data.write(to: url, options: .atomic)
        return .written(path: url.path, hash: Self.hash(data))
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
