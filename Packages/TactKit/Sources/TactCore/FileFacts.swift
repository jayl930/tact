import Foundation

/// What macOS says of a Markdown file without opening it. One of these differs once the file was written, replaced or renamed.
struct FileFacts: Equatable, Sendable {
    let size: Int
    let contentChanged: Date
    /// A tool that puts back the time above, as some that sync do, still changes this one.
    let attributesChanged: Date

    /// Asked for together as a folder is read, which is much faster than file by file.
    static let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                                         .attributeModificationDateKey, .ubiquitousItemDownloadingStatusKey]

    /// Nil for one that isn't to be read: it isn't a file, it is far larger than any Tact writes, or it is only in
    /// iCloud, where reading it would download it, and the rest of the folder after it.
    static func ofReadable(_ file: URL) -> FileFacts? {
        guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
              let size = values.fileSize, size < 4_000_000, values.ubiquitousItemDownloadingStatus != .notDownloaded else {
            return nil
        }
        return FileFacts(size: size, contentChanged: values.contentModificationDate ?? .distantPast,
                         attributesChanged: values.attributeModificationDate ?? .distantPast)
    }
}
