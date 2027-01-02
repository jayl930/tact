import Darwin
import Foundation

/// Every Markdown file under a folder that is a file to read, with its facts. `fts(3)` hands out each entry together
/// with what the system says of it, so nothing is asked file by file.
///
/// Hidden files and folders (.git, .obsidian, Obsidian's .trash) are left out, and so is what is in a package, which
/// macOS shows as one file. Links are not followed. What can't be read is skipped without a word, and so is a folder
/// whose list of files is only in the cloud: none of its files can be on this Mac.
struct FolderWalk {
    struct File {
        /// The path of the folder it is in, with a slash at the end.
        let folder: String
        let name: String
        let facts: FileFacts

        var path: String { folder + name }

        /// Made from the bytes the disk has: an address made from a path may put the letters of a Korean name together
        /// in another way.
        var url: URL {
            path.withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: false, relativeTo: nil) }
        }
    }

    let root: URL

    /// In the order the disk has them. The root itself may be hidden or a package: someone chose it.
    func forEach(_ body: (File) -> Void) {
        guard let start = realPath.flatMap({ strdup($0) }) else {
            return
        }
        defer { free(start) }
        guard let walk = fts_open([start, nil], FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            return
        }
        defer { fts_close(walk) }
        // The folders around the entry, from the root down, so that a folder's path is made once and not for each file.
        var folders: [String] = []
        while let next = fts_read(walk) {
            let entry = next.pointee
            let level = Int(entry.fts_level)
            switch Int32(entry.fts_info) {
            case FTS_D:
                guard !entry.fts_statp.pointee.isOnlyInCloud,
                      level == 0 || !Self.isHidden(entry) && !Self.isPackage(entry) else {
                    fts_set(walk, next, FTS_SKIP)
                    continue
                }
                let path = String(cString: entry.fts_path)
                folders.removeLast(folders.count - level)
                folders.append(path.hasSuffix("/") ? path : path + "/")
            case FTS_F:
                // A root that is a file has nothing under it.
                guard level > 0, Self.isMarkdown(entry), !Self.isHidden(entry),
                      let facts = FileFacts(ofReadable: entry.fts_statp.pointee) else {
                    continue
                }
                body(File(folder: folders[level - 1], name: String(cString: Self.name(of: entry)), facts: facts))
            default:
                continue
            }
        }
    }

    /// Where the system says the root is, which a link above it or macOS's own "/var" for "/private/var" hides. A file is
    /// known by this path from when it is found. Nil when the root isn't a folder itself: a link in its place is not
    /// followed.
    private var realPath: String? {
        var status = stat()
        guard lstat(root.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else {
            return nil
        }
        return (try? root.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath ?? root.path
    }

    /// The end of its path. Not for the root, whose path may end with a slash.
    private static func name(of entry: FTSENT) -> UnsafeMutablePointer<CChar> {
        entry.fts_path + (Int(entry.fts_pathlen) - Int(entry.fts_namelen))
    }

    private static func bytes(of entry: FTSENT) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: name(of: entry), count: Int(entry.fts_namelen))
    }

    private static func isMarkdown(_ entry: FTSENT) -> Bool {
        let end = bytes(of: entry).suffix(3)
        // This bit is all that a small letter has more than its capital.
        return end.first == UInt8(ascii: ".") && end.dropFirst().elementsEqual("md".utf8) { $0 | 0x20 == $1 }
    }

    /// By its name, or because someone hid it in Finder's way.
    private static func isHidden(_ entry: FTSENT) -> Bool {
        bytes(of: entry).first == UInt8(ascii: ".") || entry.fts_statp.pointee.st_flags & UInt32(UF_HIDDEN) != 0
    }

    /// Only a folder with an extension is asked about: few have one, and asking is slow.
    private static func isPackage(_ entry: FTSENT) -> Bool {
        guard bytes(of: entry).contains(UInt8(ascii: ".")) else {
            return false
        }
        return autoreleasepool {
            let folder = URL(fileURLWithFileSystemRepresentation: entry.fts_path, isDirectory: true, relativeTo: nil)
            return (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
        }
    }
}
