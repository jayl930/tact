import Foundation

/// The hidden lines in the Markdown files of the folders, so that a look for a missing file reads only what is new.
/// It can't be out of date: each look walks the folders and holds every entry against its file, and a file that
/// changed is read again. Nothing is in it until a file is missing.
actor FileIndex {
    struct Entry {
        let facts: FileFacts
        /// Empty for most files, and then it takes no memory of its own.
        let marks: Set<String>
    }

    /// The files of one root by their folder and name, so that a folder's path is kept once and not with each file.
    typealias Files = [String: [String: Entry]]

    /// By the path of the root they were found under.
    private(set) var known: [String: Files] = [:]
    /// The folders to go through in the next look, and that look, while it hasn't begun.
    private var asked: Set<String> = []
    private var next: Task<[String: [URL]], Never>?
    private let read: @Sendable (FolderWalk.File) -> Set<String>?

    /// `read` gives the hidden lines in a file, or nil when it can't be read: then the next look tries it again.
    init(read: @escaping @Sendable (FolderWalk.File) -> Set<String>? = FileFinder.marks(in:)) {
        self.read = read
    }

    /// The files that Tact wrote in these folders and around them (`FileFinder.roots`), by the hidden line they carry.
    /// The look begins after it was asked for, so a file that came back just before is found. Looks run one at a
    /// time, and all who ask while one runs share the one after it.
    func files(in folders: Set<String>) async -> [String: [URL]] {
        asked.formUnion(folders)
        if let next {
            return await next.value
        }
        let look = Task { begin() }
        next = look
        return await look.value
    }

    /// Without a pause from here to the end: whoever asks meanwhile waits for the actor, and finds no `next`. All of it
    /// is on one thread for the same reason, and nothing in it brings a file or a folder from the cloud.
    private func begin() -> [String: [URL]] {
        let folders = asked.sorted()
        asked = []
        next = nil
        return withoutDownloads { look(through: FileFinder.roots(for: folders.map { URL(fileURLWithPath: $0) })) }
    }

    private func look(through roots: [URL]) -> [String: [URL]] {
        var found: [String: [URL]] = [:]
        for root in roots {
            // What isn't there any more isn't in `files`, and so leaves the index.
            let files = walk(root, before: known[root.path] ?? [:], found: &found)
            // A root inside this one, from before the folder around it was added, is part of it now.
            known = known.filter { !$0.key.hasPrefix(root.path + "/") }
            known[root.path] = files
        }
        return found
    }

    private func walk(_ root: URL, before: Files, found: inout [String: [URL]]) -> Files {
        var files: Files = [:]
        // The folder the walk is in, as it was and as it is, so that its path is looked up once and not for each file:
        // with a Korean path that can take longer than the walk itself.
        var folder = "", old: [String: Entry] = [:], new: [String: Entry] = [:]
        FolderWalk(root: root).forEach { file in
            if file.folder != folder {
                files[folder] = new.isEmpty ? nil : new
                folder = file.folder
                old = before[folder] ?? [:]
                // The walk comes back to a folder after each one inside it.
                new = files.removeValue(forKey: folder) ?? [:]
            }
            let last = old[file.name]
            // What macOS hands out for each file that is read would otherwise stay in memory until the whole walk is over.
            guard let marks = last?.facts == file.facts ? last?.marks : autoreleasepool(invoking: { read(file) }) else {
                return
            }
            new[file.name] = Entry(facts: file.facts, marks: marks)
            for mark in marks {
                found[mark, default: []].append(file.url)
            }
        }
        files[folder] = new.isEmpty ? nil : new
        return files
    }
}
