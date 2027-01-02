import Darwin
import Foundation
import Testing
@testable import TactCore

/// The hidden line is read from the end of a file as the walk saw it, and the file may have changed since.
@Suite final class FileMarksTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let mark = FileKind.transcript.mark(UUID())
    private static let long = String(repeating: "회의 내용 ", count: 500)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The file as a walk finds it with this text.
    private func seen(_ text: String) throws -> FolderWalk.File {
        try write(text)
        var files: [FolderWalk.File] = []
        FolderWalk(root: folder).forEach { files.append($0) }
        return try #require(files.first)
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent("회의.md"))
    }

    @Test(arguments: ["", "short", long])
    func aFileThatGrewIsReadToItsEndNow(_ before: String) throws {
        for added in ["", "x", String(repeating: "x", count: 300), Self.long] {
            let file = try seen(before)
            #expect(FileFinder.marks(in: file) == [])
            try write(before + added + mark + "\n")
            #expect(FileFinder.marks(in: file) == [mark])
        }
    }

    @Test(arguments: ["", "short", String(repeating: "x", count: 300), long])
    func aFileThatShrankIsReadAsItIs(_ left: String) throws {
        let file = try seen(Self.long + Self.long + mark)
        #expect(FileFinder.marks(in: file) == [mark])
        try write(left)
        #expect(FileFinder.marks(in: file) == [])
        try write(left + mark)
        #expect(FileFinder.marks(in: file) == [mark])
    }

    /// The end that is read first begins anywhere in a letter of three bytes, or in the line itself.
    @Test func theLineIsFoundWhereverTheEndBegins() throws {
        for count in 200..<262 {
            let file = try seen(Self.long + mark + String(repeating: "x", count: count))
            #expect(FileFinder.marks(in: file) == [mark], "\(count)")
            let other = try seen(Self.long + String(repeating: "x", count: count - 200) + mark)
            #expect(FileFinder.marks(in: other) == [mark], "\(count)")
        }
    }

    @Test func aFileWithBothLinesHasBoth() throws {
        let summary = FileKind.summary.mark(UUID())
        #expect(FileFinder.marks(in: try seen(Self.long + mark + "\n" + summary + "\n")) == [mark, summary])
    }

    @Test func aFileThatCannotBeReadHasNoAnswer() throws {
        let file = try seen(mark)
        if getuid() != 0 {
            #expect(chmod(file.path, 0) == 0)
            #expect(FileFinder.marks(in: file) == nil)
        }
        #expect(unlink(file.path) == 0)
        #expect(FileFinder.marks(in: file) == nil)
        #expect(mkdir(file.path, 0o700) == 0)
        #expect(FileFinder.marks(in: file) == nil)
    }
}
