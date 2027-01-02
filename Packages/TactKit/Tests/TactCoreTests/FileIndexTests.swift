import Foundation
import Synchronization
import Testing
@testable import TactCore

/// The names of the files that were read, in order.
private final class Reads: Sendable {
    private let names = Mutex<[String]>([])
    /// Those since the last time.
    func take() -> [String] {
        names.withLock { names in
            defer { names = [] }
            return names.sorted()
        }
    }

    func add(_ name: String) {
        names.withLock { $0.append(name) }
    }
}

/// Each look for a missing file goes through the folders as they are then, and reads only what is new or changed.
@Suite final class FileIndexTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let reads = Reads()
    private let index: FileIndex
    private let id = UUID()
    private var mark: String { FileKind.transcript.mark(id) }

    init() throws {
        index = FileIndex { [reads] file in
            reads.add(file.lastPathComponent)
            return FileFinder.marks(in: file)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, to name: String) throws {
        let file = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// The names of the files with the hidden line.
    private func look(in place: URL? = nil) async -> [String] {
        let files = await index.files(in: [(place ?? folder).path])
        return (files[mark] ?? []).map(\.lastPathComponent).sorted()
    }

    private func knownNames() async -> [String] {
        await index.known.values.flatMap(\.values).flatMap(\.keys).sorted()
    }

    @Test func aFileThatComesBackIsFoundAtTheNextLook() async throws {
        try write("other", to: "other.md")
        #expect(await look().isEmpty)
        try write("notes\n" + mark + "\n", to: "Team/back.md")
        #expect(await look() == ["back.md"])
    }

    @Test func aFileThatDidNotChangeIsReadOnce() async throws {
        try write(mark, to: "ours.md")
        try write("other", to: "other.md")
        try write(mark, to: "not markdown.txt")
        try write(mark, to: ".hidden/ours.md")
        #expect(await look() == ["ours.md"])
        #expect(reads.take() == ["other.md", "ours.md"])
        #expect(await look() == ["ours.md"])
        #expect(reads.take().isEmpty)
    }

    @Test func aFileThatChangedIsReadAgain() async throws {
        try write(mark, to: "a.md")
        try write("other", to: "b.md")
        #expect(await look() == ["a.md"])
        _ = reads.take()
        try write("someone else's now", to: "a.md")
        #expect(await look().isEmpty)
        #expect(reads.take() == ["a.md"])
    }

    /// As long as before and with its old time put back, as some tools that sync do.
    @Test func aFileThatOnlyLooksUnchangedIsReadAgain() async throws {
        let file = folder.appendingPathComponent("a.md")
        try write(mark, to: "a.md")
        let date = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        #expect(await look() == ["a.md"])
        _ = reads.take()
        try write(FileKind.transcript.mark(UUID()), to: "a.md")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        #expect(await look().isEmpty)
        #expect(reads.take() == ["a.md"])
    }

    @Test func aFileThatIsGoneLeavesTheIndex() async throws {
        try write(mark, to: "Team/ours.md")
        try write("other", to: "other.md")
        #expect(await look() == ["ours.md"])
        #expect(await knownNames() == ["other.md", "ours.md"])
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Team"))
        #expect(await look().isEmpty)
        #expect(await knownNames() == ["other.md"])
    }

    @Test func aFileThatCannotBeReadIsTriedAgain() async throws {
        try write(mark, to: "ours.md")
        let fails = Mutex(true)
        let index = FileIndex { file in fails.withLock { $0 } ? nil : FileFinder.marks(in: file) }
        #expect(await index.files(in: [folder.path]).isEmpty)
        fails.withLock { $0 = false }
        #expect(await index.files(in: [folder.path])[mark]?.count == 1)
    }

    /// Notes are in different folders: a look in one doesn't forget the other.
    @Test func aLookElsewhereForgetsNothing() async throws {
        try write(mark, to: "One/a.md")
        try write(mark, to: "Two/b.md")
        #expect(await look(in: folder.appendingPathComponent("One")) == ["a.md"])
        #expect(await look(in: folder.appendingPathComponent("Two")) == ["b.md"])
        #expect(reads.take() == ["a.md", "b.md"])
        #expect(await look(in: folder.appendingPathComponent("One")) == ["a.md"])
        #expect(reads.take().isEmpty)
        // The folder around both has them once.
        #expect(await look() == ["a.md", "b.md"])
        #expect(await knownNames() == ["a.md", "b.md"])
    }

    @Test func everyFileIsSeen() async throws {
        for number in 0..<300 {
            try write(mark, to: "\(number % 7)/\(number).md")
        }
        #expect(await look().count == 300)
        #expect(reads.take().count == 300)
    }

    @Test func looksAskedForAtOnceReadEachFileOnce() async throws {
        try write(mark, to: "a.md")
        try write("other", to: "b.md")
        let answers = await withTaskGroup(of: [String].self) { group in
            for _ in 0..<8 {
                group.addTask { [index, folder, mark] in
                    (await index.files(in: [folder.path])[mark] ?? []).map(\.lastPathComponent)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(answers == Array(repeating: ["a.md"], count: 8))
        #expect(reads.take() == ["a.md", "b.md"])
    }

    /// The first look is past the file's folder when it comes back: whoever asks then needs a look of their own.
    @Test(.timeLimit(.minutes(1))) func aLookAskedForWhileOneRunsBeginsAfterIt() async throws {
        try write("other", to: "other.md")
        let (reading, began) = AsyncStream.makeStream(of: Void.self)
        let goOn = DispatchSemaphore(value: 0)
        let isFirst = Mutex(true)
        let index = FileIndex { file in
            let holds = isFirst.withLock { isFirst in
                defer { isFirst = false }
                return isFirst
            }
            if holds {
                began.finish()
                goOn.wait()
            }
            return FileFinder.marks(in: file)
        }
        let place = folder.path
        let first = Task { await index.files(in: [place]) }
        for await _ in reading {}
        let later = Task { await index.files(in: [place]) }
        try write(mark, to: "back.md")
        goOn.signal()
        _ = await first.value
        #expect(await later.value[mark]?.map(\.lastPathComponent) == ["back.md"])
    }

    @Test func theHiddenLineIsFoundAtTheEndOrAbove() async throws {
        let long = String(repeating: "회의 내용 ", count: 500)
        let files = ["end.md": long + mark + "\n", "above.md": mark + "\n" + long, "none.md": long, "short.md": mark, "empty.md": "",
                     // Over the place where the end of the file begins.
                     "across.md": long + mark + String(repeating: "x", count: 230)]
        for (name, text) in files {
            try write(text, to: name)
        }
        #expect(await look() == ["above.md", "across.md", "end.md", "short.md"])
    }
}
