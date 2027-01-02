import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// Counts the files that were begun.
@MainActor
private final class Begun {
    var count = 0
}

/// Files of summaries that couldn't be written when they were made.
@MainActor
@Suite struct SummaryFilesTests {
    /// A folder, and three notes whose summaries belong in it and have no file yet.
    private func make() throws -> (library: Library, folder: URL) {
        let library = Library(db: try AppDatabase.inMemory())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = Folder(name: "Notes", path: url.path, position: 0)
        try library.save(folder)
        for title in ["First", "Second", "Third"] {
            var recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                      language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
            recording.status = .done
            recording.result = MeetingResult(
                segments: [Segment(start: 0, end: 1, text: "Hello.", speaker: 0, track: .mic)],
                speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
                modelID: "fake",
                embeddingModelID: "fake"
            )
            recording.summary = MeetingSummary(text: "- Ship.", pluginID: nil, pluginName: "Alli", createdAt: Date(timeIntervalSince1970: 100))
            recording.summaryFolderID = folder.id
            try library.save(recording)
        }
        return (library, url)
    }

    private func written(in library: Library) -> Int {
        library.recordings.count { $0.summaryPath != nil }
    }

    /// Hundreds can be missing once a drive is back: the app gets its turns in between.
    @Test(.timeLimit(.minutes(1))) func missingFilesAreWrittenOneByOneAndOnce() async throws {
        let (library, folder) = try make()
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets())
        let begun = Begun()
        summarizer.languageName = { [weak summarizer] code in
            begun.count += 1
            // Called again while the first of them is written.
            summarizer?.saveMissingFiles()
            return code
        }
        summarizer.saveMissingFiles()
        summarizer.saveMissingFiles()
        #expect(written(in: library) == 0)
        #expect(summarizer.filesToWrite.count == 3)
        await summarizer.fileWriting?.value
        #expect(written(in: library) == 3)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
        #expect(summarizer.filesToWrite.isEmpty && summarizer.fileWriting == nil)
        #expect(begun.count == 3)
    }
}
