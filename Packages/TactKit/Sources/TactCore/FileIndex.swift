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
    private let read: @Sendable (URL) -> Set<String>?

    /// `read` gives the hidden lines in a file, or nil when it can't be read: then the next look tries it again.
    init(read: @escaping @Sendable (URL) -> Set<String>? = FileFinder.marks(in:)) {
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

    /// Without a pause from here to the end: whoever asks meanwhile waits for the actor, and finds no `next`.
    private func begin() -> [String: [URL]] {
        let folders = asked.sorted().map { URL(fileURLWithPath: $0) }
        asked = []
        next = nil
        return look(through: FileFinder.roots(for: folders))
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

    /// Hidden folders (.git, .obsidian, Obsidian's .trash) are skipped.
    private func walk(_ root: URL, before: Files, found: inout [String: [URL]]) -> Files {
        var files: Files = [:]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: FileFacts.keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return files
        }
        // What macOS hands out for each file would otherwise stay in memory until the whole walk is over.
        while let file = autoreleasepool(invoking: { walker.nextObject() as? URL }) {
            autoreleasepool {
                guard file.pathExtension.lowercased() == "md", let facts = FileFacts.ofReadable(file) else {
                    return
                }
                let path = file.path
                let nameStart = path.utf8.lastIndex(of: UInt8(ascii: "/")).map(path.utf8.index(after:)) ?? path.startIndex
                let folder = String(path[..<nameStart]), name = String(path[nameStart...])
                let old = before[folder]?[name]
                guard let marks = old?.facts == facts ? old?.marks : read(file) else {
                    return
                }
                files[folder, default: [:]][name] = Entry(facts: facts, marks: marks)
                for mark in marks {
                    found[mark, default: []].append(file)
                }
            }
        }
        return files
    }
}
