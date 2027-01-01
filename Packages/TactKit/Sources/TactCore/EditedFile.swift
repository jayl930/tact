import Foundation

extension TranscriptExporter {
    /// The file at `path` is there, and no longer says what Tact wrote in it, whose hash is `hash`. Not said of a
    /// file that can't be read, nor of one that is only in iCloud: reading that would download it.
    public static func isEdited(_ path: String, hash: String) -> Bool {
        guard !FileFinder.isOnlyInCloud(path), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        return Self.hash(data) != hash
    }
}
