import Foundation
import os

/// Which of a recording's two files.
public enum FileKind: Sendable {
    case transcript
    case summary

    /// The hidden line at the end of each file Tact writes, so a file that was renamed or moved, in
    /// Obsidian, Finder or by a git pull, is still known as this recording's. Hidden in Obsidian's
    /// reading view and on GitHub.
    public func mark(_ id: UUID) -> String {
        "<!-- \(key): \(id.uuidString.lowercased()) -->"
    }

    var key: String {
        switch self {
        case .transcript: "tact-id"
        case .summary: "tact-summary-id"
        }
    }
}

/// Finds the files Tact wrote after they left the place Tact put them. Tact writes a file only where
/// it left it, as it left it: one that was edited, renamed or moved is only pointed to, and one that
/// can't be found is never made again by itself.
public enum FileFinder {
    /// The file at `path`, or where macOS followed it to after a rename or a move on this Mac. Nil
    /// when it is gone, or in a Trash.
    public static func follow(path: String, bookmark: Data?) -> URL? {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        guard let bookmark else {
            return nil
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              fileManager.fileExists(atPath: url.path), !isInTrash(url) else {
            return nil
        }
        return url
    }

    public static func bookmark(for path: String) -> Data? {
        try? URL(fileURLWithPath: path).bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// The Mac's Trash, a drive's, or Obsidian's own.
    static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { [".Trash", ".Trashes", ".trash"].contains($0) }
    }

    /// Where to look for files: each folder, or the Obsidian vault or git repository it is in, where a
    /// file is most likely to be moved to. Never the home folder or above.
    static func roots(for folders: [URL]) -> [URL] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.standardizedFileURL.path
        var roots: [URL] = []
        for folder in folders {
            var root = folder.standardizedFileURL
            var candidate = root
            for _ in 0..<6 {
                if [".obsidian", ".git"].contains(where: { fileManager.fileExists(atPath: candidate.appendingPathComponent($0).path) }) {
                    root = candidate
                    break
                }
                let parent = candidate.deletingLastPathComponent()
                guard parent.path != candidate.path, parent.path != home, parent.path.hasPrefix(home) else {
                    break
                }
                candidate = parent
            }
            if !roots.contains(where: { root.path == $0.path || root.path.hasPrefix($0.path + "/") }) {
                roots.removeAll { $0.path.hasPrefix(root.path + "/") }
                roots.append(root)
            }
        }
        return roots
    }

    /// The Markdown files under `roots` that carry one of `marks`, by mark. Hidden folders (.git,
    /// .obsidian, Obsidian's .trash) are skipped.
    static func scan(_ roots: [URL], for marks: Set<String>, limit: Int = 20_000) -> [String: [URL]] {
        var found: [String: [URL]] = [:]
        var seen = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        for root in roots {
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
                continue
            }
            for case let file as URL in files where file.pathExtension.lowercased() == "md" {
                seen += 1
                guard seen <= limit else {
                    return found
                }
                let values = try? file.resourceValues(forKeys: Set(keys))
                guard values?.isRegularFile == true, (values?.fileSize ?? 0) < 4_000_000,
                      let text = try? String(contentsOf: file, encoding: .utf8), text.contains("<!-- tact-") else {
                    continue
                }
                for mark in marks where text.contains(mark) {
                    found[mark, default: []].append(file)
                }
            }
        }
        return found
    }
}

/// What a look for a recording's file found.
struct FileLook: Sendable {
    let id: UUID
    let kind: FileKind
    let path: String
    let hash: String?
    let bookmark: Data?
    /// Where it is now, or nil if it can't be found.
    var found: String?
}

@MainActor
extension Library {
    /// Looks for every file Tact wrote: one that was moved or renamed is followed (and from then on
    /// left as it is), a file from before Tact kept bookmarks gets one, and `missingFiles` names the ones
    /// that can't be found. With `scan`, the folders are read for the hidden line of a missing file.
    public func findFiles(scan: Bool) async {
        var looks: [FileLook] = []
        for recording in recordings {
            if let path = recording.exportPath {
                looks.append(FileLook(id: recording.id, kind: .transcript, path: path, hash: recording.exportHash,
                                      bookmark: recording.exportBookmark))
            }
            if let path = recording.summaryPath {
                looks.append(FileLook(id: recording.id, kind: .summary, path: path, hash: recording.summaryHash,
                                      bookmark: recording.summaryBookmark))
            }
        }
        let folders = folders.map(\.url)
        let done = await Task.detached(priority: .utility) {
            Self.look(looks, folders: folders, scan: scan)
        }.value
        apply(done)
    }

    nonisolated static func look(_ looks: [FileLook], folders: [URL], scan: Bool) -> [FileLook] {
        var looks = looks.map { look in
            var look = look
            look.found = FileFinder.follow(path: look.path, bookmark: look.bookmark)?.path
            return look
        }
        let missing = looks.filter { $0.found == nil }
        guard scan, !missing.isEmpty else {
            return looks
        }
        let marks = Set(missing.map { $0.kind.mark($0.id) })
        let found = FileFinder.scan(FileFinder.roots(for: folders + missing.map {
            URL(fileURLWithPath: $0.path).deletingLastPathComponent()
        }), for: marks)
        let known = Set(looks.compactMap(\.found))
        for index in looks.indices where looks[index].found == nil {
            let candidates = (found[looks[index].kind.mark(looks[index].id)] ?? []).filter { !known.contains($0.path) }
            // A copy carries the same line: the one with Tact's own text, else the only one, else none.
            let ours = candidates.filter { file in
                (try? Data(contentsOf: file)).map(TranscriptExporter.hash) == looks[index].hash
            }
            if let file = ours.count == 1 ? ours.first : (candidates.count == 1 ? candidates.first : nil) {
                looks[index].found = file.path
            }
        }
        return looks
    }

    private func apply(_ looks: [FileLook]) {
        var missing: Set<String> = []
        for look in looks {
            guard let found = look.found else {
                missing.insert(look.path)
                continue
            }
            guard let recording = recording(look.id) else {
                continue
            }
            let moved = found != look.path
            guard moved || look.bookmark == nil else {
                continue
            }
            // Moved or renamed by someone else: Tact points to it from now on and leaves it as it is.
            let bookmark = FileFinder.bookmark(for: found)
            try? update(recording.id) { recording in
                switch look.kind {
                case .transcript where recording.exportPath == look.path:
                    recording.exportPath = found
                    recording.exportBookmark = bookmark
                    if moved { recording.exportHash = nil }
                case .summary where recording.summaryPath == look.path:
                    recording.summaryPath = found
                    recording.summaryBookmark = bookmark
                    if moved { recording.summaryHash = nil }
                default:
                    break
                }
            }
        }
        if missing != missingFiles {
            missingFiles = missing
        }
    }
}
