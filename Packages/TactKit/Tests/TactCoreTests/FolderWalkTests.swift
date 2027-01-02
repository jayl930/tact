import Darwin
import Foundation
import Synchronization
import Testing
@testable import TactCore

/// The walk through the folders against the plain one: Foundation's own enumerator, with each file asked about by itself.
@Suite final class FolderWalkTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        // The test that closes a folder may have ended before it opened it again.
        chmod(root.appendingPathComponent("Closed").path, 0o700)
        try? FileManager.default.removeItem(at: root)
    }

    /// By the system's own calls, which take a name as it is: Foundation may put its letters together in another way.
    @discardableResult
    private func write(_ name: String, size: Int = 5) throws -> URL {
        var path = root.path
        for folder in name.split(separator: "/").dropLast() {
            path += "/" + String(folder)
            #expect(mkdir(path, 0o700) == 0 || errno == EEXIST)
        }
        path = root.path + "/" + name
        let file = open(path, O_CREAT | O_WRONLY, 0o600)
        try #require(file >= 0)
        #expect(ftruncate(file, off_t(size)) == 0)
        close(file)
        return URL(fileURLWithPath: path)
    }

    /// By the bytes of its path from `root`: Swift takes "é" in one piece and in two for the same, and macOS may give
    /// the temporary folder another path.
    private func place(_ path: String) -> [UInt8] {
        guard let start = path.range(of: root.lastPathComponent)?.upperBound else {
            Issue.record("\(path) isn't in the folder")
            return []
        }
        return Array(path[start...].utf8)
    }

    private func walked(_ folder: URL) -> [[UInt8]: FileFacts] {
        var files: [[UInt8]: FileFacts] = [:]
        let real = realPath(of: folder)
        FolderWalk(root: folder).forEach { file in
            #expect(real.map { file.url.path.hasPrefix($0 + "/") } == true)
            // The index keeps the folder and the name; who looks for a file gets the address.
            #expect(place(file.folder + file.name) == place(file.url.path))
            #expect(!file.name.contains("/") && file.folder.hasSuffix("/"))
            let twice = files.updateValue(file.facts, forKey: place(file.url.path))
            #expect(twice == nil)
        }
        return files
    }

    /// Without links above it: a Mac's temporary folder is given as /var and is in /private/var.
    private func realPath(of folder: URL) -> String? {
        guard let path = realpath(folder.path, nil) else {
            return nil
        }
        defer { free(path) }
        return String(cString: path)
    }

    private func names(_ folder: URL) -> [String] {
        names(walked(folder))
    }

    private func names<Facts>(_ files: [[UInt8]: Facts]) -> [String] {
        files.keys.compactMap { String(bytes: $0, encoding: .utf8) }.sorted()
    }

    /// Both walks have the same files with the same facts. Gives how many.
    private func compare(_ folder: URL, _ comment: Comment? = nil) -> Int {
        let files = walked(folder)
        var plain: [[UInt8]: PlainWalk.Facts] = [:]
        for (file, facts) in PlainWalk.files(under: folder) {
            plain[place(file.path)] = facts
        }
        #expect(names(files) == names(plain), comment)
        let haveTheSameBytes = Set(files.keys) == Set(plain.keys)
        #expect(haveTheSameBytes, comment)
        for (path, facts) in files {
            guard let other = plain[path] else {
                continue
            }
            #expect(facts.size == other.size, comment)
            #expect(isSame(facts.contentChanged, other.contentChanged), comment)
            if let changed = other.attributesChanged {
                #expect(isSame(facts.attributesChanged, changed), comment)
            }
        }
        return files.count
    }

    /// As near as a `Date` can tell.
    private func isSame(_ moment: FileFacts.Moment, _ date: Date) -> Bool {
        abs(Double(moment.seconds) + Double(moment.nanoseconds) / 1_000_000_000 - date.timeIntervalSince1970) < 0.000_001
    }

    @Test func findsWhatThePlainWalkFinds() throws {
        let composed = "회의 é".precomposedStringWithCanonicalMapping, decomposed = "기록 é".decomposedStringWithCanonicalMapping
        for name in ["a.md", "b.MD", "c.Md", "d.mD", "two.dots.md", "no extension", "md", "text.txt", "a.mdx", "a.md.txt", "a.md~",
                     "One/a.md", "One/Two/a.md", "One/Two/Three/b.md", "2026.01/a.md", "Folder.md/a.md", "With space/a b.md",
                     ".hidden.md", ".md", ".git/a.md", "One/.obsidian/Deep/a.md",
                     "\(composed).md", "\(decomposed).md", "\(composed)/\(decomposed).md", "\(decomposed)/\(composed).md",
                     "\(decomposed)/\(composed)/a.md"] {
            try write(name)
        }
        try write("empty.md", size: 0)
        try write("largest.md", size: 3_999_999)
        try write("too large.md", size: 4_000_000)
        let old = try write("old.md")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000.25)], ofItemAtPath: old.path)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        for (link, target) in [("link.md", "a.md"), ("Link", "One"), ("Folder link.md", "One"), ("nowhere.md", "none.md"), ("Around", ".")] {
            try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent(link).path, withDestinationPath: target)
        }
        #expect(compare(root) == 19)
        let files = walked(root)
        #expect(files[Array("/largest.md".utf8)]?.size == 3_999_999)
        #expect(files[Array("/too large.md".utf8)] == nil)
        // As each name was made.
        #expect(files[Array("/\(decomposed)/\(composed).md".utf8)] != nil)
        #expect(files[Array("/\(composed)/\(decomposed).md".utf8)] != nil)
    }

    @Test func aRootIsTakenAsThePlainWalkTakesIt() throws {
        for folder in ["Plain", ".hidden", "Folder.md", "Two/One"] {
            try write(folder + "/a.md")
            try write(folder + "/In/b.md")
            #expect(compare(root.appendingPathComponent(folder), "\(folder)") == 2)
        }
        let file = try write("file.md")
        #expect(compare(file) == 0)
        #expect(compare(root.appendingPathComponent("none")) == 0)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("Link").path, withDestinationPath: "Plain")
        #expect(compare(root.appendingPathComponent("Link")) == 0)
    }

    /// The path a file is found under is the one the library keeps for it.
    @Test func aRootBehindALinkIsWalkedWhereItReallyIs() throws {
        try write("Real/Notes/a.md")
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("Alias").path, withDestinationPath: "Real")
        let notes = root.appendingPathComponent("Alias/Notes")
        let real = try #require(realPath(of: root)) + "/Real/Notes/a.md"
        var found: [String] = []
        FolderWalk(root: notes).forEach { found.append($0.url.path) }
        #expect(found == [real])
        // Foundation on Linux keeps the path it was given.
        #if os(macOS)
        #expect(PlainWalk.files(under: notes).map(\.0.path) == [real])
        #endif
    }

    /// Who may read everything can't be kept out of a folder.
    @Test(.enabled(if: getuid() != 0)) func aFolderThatCannotBeReadIsSkipped() throws {
        for name in ["Before/a.md", "Closed/a.md", "Later/a.md", "z.md"] {
            try write(name)
        }
        let closed = root.appendingPathComponent("Closed")
        #expect(chmod(closed.path, 0) == 0)
        #expect(compare(root) == 3)
        #expect(compare(closed) == 0)
    }

    @Test func aPackageIsNotEntered() throws {
        for name in ["Thing.app/a.md", "Thing.app/Contents/a.md", "In/Thing.app/a.md", "In/a.md", "2026.01/a.md"] {
            try write(name)
        }
        #expect(names(root) == ["/2026.01/a.md", "/In/a.md"])
        #if os(macOS)
        #expect(compare(root) == 2)
        #endif
    }

    /// A tool can write a file twice before the clock a `Date` keeps has moved on.
    @Test func aChangeOneNanosecondLaterIsAChange() throws {
        let file = try write("a.md")
        func changed(at nanoseconds: Int) -> FileFacts.Moment? {
            let time = timespec(tv_sec: 1_800_000_000, tv_nsec: nanoseconds)
            #expect(utimensat(AT_FDCWD, file.path, [time, time], 0) == 0)
            return walked(root).values.first?.contentChanged
        }
        let first = changed(at: 500_000_001), second = changed(at: 500_000_002)
        #expect(first?.nanoseconds == 500_000_001)
        #expect(second?.nanoseconds == 500_000_002)
        #expect(first != second)
    }

    /// The walk leaves a folder for each one inside it, and comes back.
    @Test func filesBesideFoldersAreKnownAtTheNextLook() async throws {
        for number in 0..<50 {
            try write("\(number).md")
            try write("In/\(number).md")
            try write("\(number)/a.md")
            try write("In/\(number)/a.md")
        }
        let reads = Mutex(0)
        let index = FileIndex { _ in
            reads.withLock { $0 += 1 }
            return ["mark"]
        }
        #expect(await index.files(in: [root.path])["mark"]?.count == 200)
        #expect(await index.known.values.flatMap(\.values).map(\.count).reduce(0, +) == 200)
        #expect(await index.files(in: [root.path])["mark"]?.count == 200)
        #expect(reads.withLock { $0 } == 200)
    }

    /// Only the system can make such a file or folder, so this is what it says of one.
    @Test func whatIsOnlyInTheCloudIsNotToBeRead() throws {
        let file = try write("a.md")
        var status = stat()
        let answer = lstat(file.path, &status)
        #expect(answer == 0)
        #expect(!status.isOnlyInCloud && FileFacts(ofReadable: status) != nil)
        status.st_flags |= UInt32(SF_DATALESS)
        #expect(status.isOnlyInCloud && FileFacts(ofReadable: status) == nil)
    }

    #if os(macOS)
    /// Hidden the way Finder does it, without a dot.
    @Test func whatIsHiddenByItsFlagIsSkipped() throws {
        for name in ["a.md", "hidden.md", "Hidden/a.md"] {
            try write(name)
        }
        for name in ["hidden.md", "Hidden"] {
            #expect(chflags(root.appendingPathComponent(name).path, UInt32(UF_HIDDEN)) == 0)
        }
        #expect(names(root) == ["/a.md"])
        #expect(compare(root) == 1)
    }
    #endif
}

/// The walk as Foundation does it.
private enum PlainWalk {
    struct Facts {
        let size: Int
        let contentChanged: Date
        /// Nil where Foundation doesn't tell.
        let attributesChanged: Date?
    }

    #if os(macOS)
    private static let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                                                 .attributeModificationDateKey, .ubiquitousItemDownloadingStatusKey]
    #else
    private static let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
    #endif

    static func files(under root: URL) -> [(URL, Facts)] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        var files: [(URL, Facts)] = []
        while let file = walker.nextObject() as? URL {
            if file.pathExtension.lowercased() == "md", let facts = facts(of: file) {
                files.append((file, facts))
            }
        }
        return files
    }

    private static func facts(of file: URL) -> Facts? {
        guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
              let size = values.fileSize, size < 4_000_000, values.ubiquitousItemDownloadingStatus != .notDownloaded else {
            return nil
        }
        return Facts(size: size, contentChanged: values.contentModificationDate ?? .distantPast,
                     attributesChanged: values.attributeModificationDate)
    }
}
