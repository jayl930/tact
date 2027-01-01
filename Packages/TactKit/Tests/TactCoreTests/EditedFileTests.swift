import Foundation
import Testing
@testable import TactCore

/// The place chip says of a file whether it was edited outside Tact.
@Suite struct EditedFileTests {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).md")

    /// As Tact writes a file, with the hash it keeps of it.
    private func write(_ text: String) throws -> String {
        let data = Data(text.utf8)
        try data.write(to: file)
        return TranscriptExporter.hash(data)
    }

    @Test func aFileAsTactWroteItIsNotEdited() throws {
        let hash = try write("# Standup\n")
        #expect(!TranscriptExporter.isEdited(file.path, hash: hash))
    }

    @Test func aChangedFileIsEditedUntilItIsAsBefore() throws {
        let hash = try write("# Standup\n")
        _ = try write("# Standup\n\nMy own note\n")
        #expect(TranscriptExporter.isEdited(file.path, hash: hash))
        _ = try write("# Standup\n")
        #expect(!TranscriptExporter.isEdited(file.path, hash: hash))
    }

    @Test func aFileThatIsGoneIsNotEdited() throws {
        let hash = try write("# Standup\n")
        try FileManager.default.removeItem(at: file)
        #expect(!TranscriptExporter.isEdited(file.path, hash: hash))
    }
}
