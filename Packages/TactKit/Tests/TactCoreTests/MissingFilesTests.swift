import Foundation
@testable import TactCore
import TactEngineKit
import Testing

private struct NoEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.unreadableAudio
    }
}

/// The files that weren't written yet, hundreds perhaps: one by one, and each once.
@MainActor
@Suite struct MissingFilesTests {
    private let library: Library
    private let queue: ProcessingQueue
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        library = try Library(db: AppDatabase.inMemory())
        queue = ProcessingQueue(library: library, engine: NoEngine()) { nil }
    }

    private func folder(_ name: String) throws -> Folder {
        let place = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let folder = Folder(name: name, path: place.path, position: library.folders.count)
        try library.save(folder)
        return folder
    }

    /// A transcript that belongs in the folder, and isn't there.
    private func note(_ title: String, in folder: Folder) throws -> Recording.ID {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson, language: "en",
                                  folderID: folder.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        let segment = Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)
        recording.result = MeetingResult(segments: [segment], speakers: [], modelID: "m", embeddingModelID: "e")
        try library.save(recording)
        return recording.id
    }

    private func files(in folder: Folder) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path) }

    @Test(.timeLimit(.minutes(1))) func askedAgainMeanwhileNoneIsWrittenTwice() async throws {
        let place = try folder("Notes")
        let ids = try ["One", "Two", "Three"].map { try note($0, in: place) }
        var written: [Recording.ID] = []
        queue.onExport = { [queue] id, _ in
            written.append(id)
            queue.saveMissingFiles { $0 }
        }
        let saving = queue.saveMissingFiles { $0 }
        queue.saveMissingFiles { $0 }
        // Whoever asks doesn't wait for them.
        #expect(written.isEmpty)
        await saving.value
        #expect(written.count == 3 && Set(written) == Set(ids))
        #expect(try files(in: place).count == 3)
    }

    /// The drive came back while the others were being written.
    @Test(.timeLimit(.minutes(1))) func oneThatFailedIsTriedAgainWhenAskedAgain() async throws {
        let (away, place) = try (folder("Drive"), folder("Notes"))
        let (late, other) = try (note("Late", in: away), note("Other", in: place))
        let parked = base.appendingPathComponent("Parked")
        try FileManager.default.moveItem(at: away.url, to: parked)
        var written: [Recording.ID] = []
        queue.onExport = { [queue, library] id, _ in
            written.append(id)
            if id == late, library.row(late)?.fileNotSaved == true {
                try? FileManager.default.moveItem(at: parked, to: away.url)
                queue.saveMissingFiles { $0 }
            }
        }
        await queue.saveMissingFiles { $0 }.value
        #expect(written.filter { $0 == late }.count == 2 && written.filter { $0 == other }.count == 1)
        #expect(try files(in: away).count == 1)
        #expect(library.row(late)?.fileNotSaved == false)
    }

    /// The next time there is something to write, it is.
    @Test(.timeLimit(.minutes(1))) func itStartsAnewOnceItIsDone() async throws {
        let place = try folder("Notes")
        for title in ["One", "Two"] {
            _ = try note(title, in: place)
            await queue.saveMissingFiles { $0 }.value
        }
        #expect(try files(in: place).count == 2)
    }
}
