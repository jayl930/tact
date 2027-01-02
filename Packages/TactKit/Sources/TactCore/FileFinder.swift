import Darwin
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

    /// The file is in iCloud and not on this Mac: reading it would download it, and wait for that.
    public static func isOnlyInCloud(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        return values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// Asks macOS to bring such a file to this Mac, without waiting for it.
    static func download(_ path: String) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: URL(fileURLWithPath: path))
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

    /// The hidden lines in a file, or nil when it can't be read. Tact writes them at its very end, so the rest of its
    /// files isn't read, only of others, of one with something added under it, and of one that isn't as long any more
    /// as the walk saw it.
    static func marks(in file: FolderWalk.File) -> Set<String>? {
        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            return nil
        }
        defer { close(descriptor) }
        let length = min(file.facts.size, 256), start = file.facts.size - length
        // One more than there should be, so that a file that grew shows.
        let atEnd: Set<String>? = withUnsafeTemporaryAllocation(byteCount: length + 1, alignment: 1) { end in
            guard pread(descriptor, end.baseAddress, end.count, off_t(start)) == length else {
                return nil
            }
            return marks(in: UnsafeRawBufferPointer(rebasing: end[..<length]))
        }
        if let atEnd, start == 0 || !atEnd.isEmpty {
            return atEnd
        }
        return whole(descriptor)?.withUnsafeBytes { marks(in: $0) }
    }

    /// An open file from its beginning, which is where `pread` leaves it, to where it ends now. Nil when it can't be read.
    private static func whole(_ descriptor: Int32) -> [UInt8]? {
        withUnsafeTemporaryAllocation(byteCount: 65_536, alignment: 1) { part in
            var text: [UInt8] = []
            while true {
                let count = read(descriptor, part.baseAddress, part.count)
                guard count > 0 else {
                    return count == 0 ? text : nil
                }
                text.append(contentsOf: part[..<count])
            }
        }
    }

    private static func marks(in text: UnsafeRawBufferPointer) -> Set<String> {
        // Most files have none, and looking through the bytes is far faster than making text of them. The text begins
        // at the first line: what is above may begin in the middle of a letter.
        let line: StaticString = "<!-- tact-"
        guard let all = text.baseAddress, let first = memmem(all, text.count, line.utf8Start, line.utf8CodeUnitCount),
              let text = String(bytes: text[(UnsafeRawPointer(first) - all)...], encoding: .utf8) else {
            return []
        }
        return Set(text.matches(of: #/<!-- tact-(?:summary-)?id: [0-9a-f\-]{36} -->/#).map { String($0.output) })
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

/// Where a recording's files are after their folder moved, for those that are there.
struct MovedFiles: Sendable {
    struct File: Sendable {
        let old: String
        let new: String
        let bookmark: Data?

        /// Where a file from somewhere in `old` is in `new`, if it is there. Swift takes a Korean name for the same
        /// however its letters are put together, which differs between a path that was picked and one that was read.
        init?(_ path: String?, from old: String, to new: String) {
            guard let path, path.hasPrefix(old + "/") else {
                return nil
            }
            let place = new + String(path.dropFirst(old.count))
            guard FileManager.default.fileExists(atPath: place) else {
                return nil
            }
            self.old = path
            self.new = place
            bookmark = FileFinder.bookmark(for: place)
        }
    }

    let transcript: File?
    let summary: File?

    init?(of recording: Recording, from old: String, to new: String) {
        transcript = File(recording.exportPath, from: old, to: new)
        summary = File(recording.summaryPath, from: old, to: new)
        if transcript == nil, summary == nil {
            return nil
        }
    }
}

@MainActor
extension Library {
    /// Looks for a recording's transcript and summary files, when it is opened: one that was moved or
    /// renamed is followed (and from then on left as it is), and `missingFiles` names the ones that can't
    /// be found. Only for one macOS lost track of, by a git pull say, are the folders read for its hidden
    /// line (`FileIndex`). Nothing looks for the files of recordings that aren't used: writing a file checks it
    /// by itself.
    public func findFiles(of id: Recording.ID) async {
        guard let recording = row(id) else {
            return
        }
        let looks = looks(for: recording)
        guard !looks.isEmpty else {
            return
        }
        let followed = await Task.detached(priority: .userInitiated) {
            let followed = Self.follow(looks)
            // A file of Tact's that is only in iCloud will be needed here: a change to the note writes it.
            for look in followed where look.hash != nil {
                if let path = look.found, FileFinder.isOnlyInCloud(path) {
                    FileFinder.download(path)
                }
            }
            return followed
        }.value
        apply(followed.filter { $0.found != nil })
        let missing = followed.filter { $0.found == nil }
        guard !missing.isEmpty else {
            return
        }
        let files = await filesByMark(places(of: missing))
        apply(await Task.detached(priority: .utility) { Self.match(missing, with: files) }.value)
    }

    /// Files from before Tact kept bookmarks get one while they are still where it left them. Once, at launch.
    public func addMissingBookmarks() async {
        let looks = recordings.flatMap(looks(for:)).filter { $0.bookmark == nil }
        guard !looks.isEmpty else {
            return
        }
        apply(await Task.detached(priority: .utility) { Self.follow(looks) }.value.filter { $0.found != nil })
    }

    /// A folder is somewhere else now, with its files: the transcripts and summaries saved in it are where they were in
    /// it, and still Tact's to write. `old` is the path it had, and both are without a slash at the end. A file that
    /// isn't there stays as it is known. The folder and its recordings are saved together, or none of them.
    public func filesMoved(with folder: Folder, from old: String) async throws {
        let files = await Task.detached(priority: .userInitiated) { [recordings] in
            var files: [Recording.ID: MovedFiles] = [:]
            for recording in recordings {
                files[recording.id] = MovedFiles(of: recording, from: old, to: folder.path)
            }
            return files
        }.value
        try save(folder, with: files)
    }

    /// A file that was saved elsewhere while the others were looked for stays there.
    func save(_ folder: Folder, with files: [Recording.ID: MovedFiles]) throws {
        try update(folder, changing: Array(files.keys)) { recording in
            let moved = files[recording.id]
            if let transcript = moved?.transcript, recording.exportPath == transcript.old {
                recording.exportPath = transcript.new
                recording.exportBookmark = transcript.bookmark
            }
            if let summary = moved?.summary, recording.summaryPath == summary.old {
                recording.summaryPath = summary.new
                recording.summaryBookmark = summary.bookmark
            }
        }
    }

    private func looks(for recording: Recording) -> [FileLook] {
        var looks: [FileLook] = []
        if let path = recording.exportPath {
            looks.append(FileLook(id: recording.id, kind: .transcript, path: path, hash: recording.exportHash,
                                  bookmark: recording.exportBookmark))
        }
        if let path = recording.summaryPath {
            looks.append(FileLook(id: recording.id, kind: .summary, path: path, hash: recording.summaryHash,
                                  bookmark: recording.summaryBookmark))
        }
        return looks
    }

    /// The saved folders, and the one a file was in if that is none of them any more.
    private func places(of missing: [FileLook]) -> Set<String> {
        var places = Set(folders.map(\.url.standardizedFileURL.path))
        for look in missing {
            let place = URL(fileURLWithPath: look.path).deletingLastPathComponent().standardizedFileURL.path
            if !places.contains(where: { place == $0 || place.hasPrefix($0 + "/") }) {
                places.insert(place)
            }
        }
        return places
    }

    nonisolated private static func follow(_ looks: [FileLook]) -> [FileLook] {
        looks.map { look in
            var look = look
            look.found = FileFinder.follow(path: look.path, bookmark: look.bookmark)?.path
            return look
        }
    }

    nonisolated private static func match(_ looks: [FileLook], with files: [String: [URL]]) -> [FileLook] {
        looks.map { look in
            let mark = look.kind.mark(look.id)
            // Someone may have put the transcript and the summary in one note: only its last line was read.
            let other = (look.kind == .transcript ? FileKind.summary : .transcript).mark(look.id)
            // Read again: another note may have taken the name since.
            let candidates = Set((files[mark] ?? []) + (files[other] ?? [])).filter { file in
                (try? String(contentsOf: file, encoding: .utf8))?.contains(mark) == true
            }
            // A copy carries the same line: the one with Tact's own text, else the only one, else none.
            let ours = candidates.filter { file in
                (try? Data(contentsOf: file)).map(TranscriptExporter.hash) == look.hash
            }
            var look = look
            look.found = (ours.count == 1 ? ours.first : candidates.count == 1 ? candidates.first : nil)?.path
            return look
        }
    }

    private func apply(_ looks: [FileLook]) {
        var missing = missingFiles
        for look in looks {
            // Looking can take a while: the file may be back, or the user may have saved it again.
            let isThere = FileManager.default.fileExists(atPath: look.path)
            guard let found = isThere ? look.path : look.found else {
                missing.insert(look.path)
                continue
            }
            missing.remove(look.path)
            let moved = found != look.path
            guard moved || look.bookmark == nil else {
                continue
            }
            // Moved or renamed by someone else: Tact points to it from now on and leaves it as it is.
            let bookmark = FileFinder.bookmark(for: found)
            try? update(look.id) { recording in
                switch look.kind {
                case .transcript where recording.exportPath == look.path && recording.exportHash == look.hash:
                    recording.exportPath = found
                    recording.exportBookmark = bookmark
                    if moved { recording.exportHash = nil }
                case .summary where recording.summaryPath == look.path && recording.summaryHash == look.hash:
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
