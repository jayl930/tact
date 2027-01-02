import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private func makeRecording(status: Recording.Status = .queued, startedAt: Date = Date(timeIntervalSince1970: 0)) -> Recording {
    var recording = Recording(
        title: "Daily standup",
        meetingID: nil,
        startedAt: startedAt,
        mode: .hybrid,
        language: "ko",
        folderID: nil,
        attendeeIDs: [],
        audioDirectory: "/tmp/x",
        hasSystemTrack: true
    )
    recording.status = status
    return recording
}

@Suite struct QueuePolicyTests {
    @Test func picksOldestDueQueuedRecording() {
        var later = makeRecording(startedAt: Date(timeIntervalSince1970: 100))
        let older = makeRecording(startedAt: Date(timeIntervalSince1970: 50))
        var notDue = makeRecording(startedAt: Date(timeIntervalSince1970: 10))
        notDue.nextAttemptAt = Date(timeIntervalSince1970: 1_000)
        later.title = "later"
        let next = QueuePolicy.next(in: [later, older, notDue], now: Date(timeIntervalSince1970: 500))
        #expect(next?.id == older.id)
        let other = QueuePolicy.next(in: [later, older, notDue], now: Date(timeIntervalSince1970: 500), except: [older.id])
        #expect(other?.id == later.id)
    }

    /// The choice is saved by its raw value, so the words for it can change.
    @Test func timingIsNamedInTheLanguageAndSavedWithoutIt() {
        #expect(TranscriptionTiming.allCases.map { $0.title(.english) } == ["Immediately", "On return", "Manual"])
        #expect(TranscriptionTiming.allCases.map { $0.title(.korean) } == ["즉시", "복귀 후", "수동"])
        #expect(TranscriptionTiming.allCases.map(\.rawValue) == ["immediately", "onReturn", "manual"])
    }

    @Test func retriesWithBackoffThenFails() {
        var recording = makeRecording(status: .processing)
        recording.attempts = 1
        let first = QueuePolicy.afterFailure(recording, error: "x", now: Date(timeIntervalSince1970: 0))
        #expect(first.status == .queued)
        #expect(first.nextAttemptAt == Date(timeIntervalSince1970: 30))
        recording.attempts = QueuePolicy.maxAttempts
        #expect(QueuePolicy.afterFailure(recording, error: "x", now: Date()).status == .failed)
    }

    @Test func recoversInterruptedWork() {
        #expect(QueuePolicy.recoverAfterLaunch(makeRecording(status: .processing))?.status == .queued)
        #expect(QueuePolicy.recoverAfterLaunch(makeRecording(status: .recording))?.status == .waiting)
        #expect(QueuePolicy.recoverAfterLaunch(makeRecording(status: .done)) == nil)
    }

    /// Quitting Tact mid-transcription isn't a failure, so it doesn't use up a retry.
    @Test func interruptedAttemptDoesNotCount() {
        var recording = makeRecording(status: .processing)
        recording.attempts = QueuePolicy.maxAttempts
        #expect(QueuePolicy.recoverAfterLaunch(recording)?.attempts == QueuePolicy.maxAttempts - 1)
    }

    @Test func retentionKeepsUntranscribedAudio() {
        let now = Date(timeIntervalSince1970: 40 * 86_400)
        let oldDone = makeRecording(status: .done, startedAt: Date(timeIntervalSince1970: 0))
        let oldFailed = makeRecording(status: .failed, startedAt: Date(timeIntervalSince1970: 0))
        let expired = RetentionPolicy.expiredAudio(in: [oldDone, oldFailed], keepDays: 30, now: now)
        #expect(expired.map(\.id) == [oldDone.id])
        #expect(RetentionPolicy.expiredAudio(in: [oldDone], keepDays: nil, now: now).isEmpty)
        // Recorded long ago, uploaded yesterday.
        #expect(RetentionPolicy.expiredAudio(in: [oldDone], keepDays: 30, now: now) { _ in now.addingTimeInterval(-86_400) }.isEmpty)
    }

    @Test func findsAudioFoldersNoRecordingUses() {
        var kept = makeRecording(status: .done)
        kept.audioDirectory = "/Audio/\(kept.id.uuidString)"
        let orphan = UUID().uuidString
        let found = RetentionPolicy.unusedAudioFolders([kept.id.uuidString, orphan, ".DS_Store", "Notes"], recordings: [kept])
        #expect(found == [orphan])
    }
}

/// Ends every job the same way.
private struct EndingEngine: Engine {
    let ending: Result<EngineResult, EngineError>

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        try ending.get()
    }
}

/// What becomes of a recording, and when, by what the engine says of its failure.
@MainActor
@Suite struct FailureKindTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_000)
    private let library: Library

    init() throws {
        library = try Library(db: AppDatabase.inMemory())
    }

    private func add(attempts: Int = 0, transcribed: Bool = false) throws -> Recording.ID {
        var recording = makeRecording()
        recording.audioDirectory = "/nowhere"
        recording.attempts = attempts
        if transcribed {
            recording.result = MeetingResult(segments: [], speakers: [], modelID: "m", embeddingModelID: "e")
        }
        try library.save(recording)
        return recording.id
    }

    /// Runs what is due, and returns the recording with what was told of it.
    private func run(_ id: Recording.ID, ending: Result<EngineResult, EngineError>, at time: Date = Self.now,
                     hasModel: Bool = true) async throws -> (recording: Recording, told: [String]) {
        let queue = ProcessingQueue(library: library, engine: EndingEngine(ending: ending), now: { time }, context: {
            hasModel ? .init(modelID: "m", modelDirectory: "/m", languageName: { $0 }) : nil
        })
        var told: [String] = []
        queue.onFailure = { _, reason in told.append(reason) }
        queue.kick()
        await queue.worker?.value
        return (try #require(library.recording(id)), told)
    }

    @Test(arguments: [EngineError.permanent("Unsupported audio format: /a.x"), .unreadableAudio])
    func aFailureThatCannotChangeIsToldAtTheFirstAttempt(_ error: EngineError) async throws {
        let (failed, told) = try await run(try add(), ending: .failure(error))
        #expect(failed.status == .failed && failed.attempts == 1 && failed.nextAttemptAt == nil)
        #expect(failed.lastError == error.localizedDescription)
        #expect(told == [error.localizedDescription])
    }

    @Test(arguments: [EngineError.failed("Transcription failed (7)."), .crashed], [(0, 30.0), (1, 120.0)])
    func aFailureThatMayPassIsTriedAgainLater(_ error: EngineError, _ tries: (before: Int, wait: Double)) async throws {
        let (failed, told) = try await run(try add(attempts: tries.before), ending: .failure(error))
        #expect(failed.status == .queued && failed.attempts == tries.before + 1)
        #expect(failed.nextAttemptAt == Self.now.addingTimeInterval(tries.wait))
        #expect(failed.lastError == error.localizedDescription)
        #expect(told.isEmpty)
    }

    @Test func aFailureThatMayPassIsToldAfterTheLastAttempt() async throws {
        let (failed, told) = try await run(try add(attempts: QueuePolicy.maxAttempts - 1), ending: .failure(.failed("x")))
        #expect(failed.status == .failed && failed.nextAttemptAt == nil && failed.lastError == "x")
        #expect(told == ["x"])
    }

    @Test func aTranscriptStaysWhenMakingItAgainCannotWork() async throws {
        let (kept, _) = try await run(try add(transcribed: true), ending: .failure(.permanent("x")))
        #expect(kept.status == .done && kept.attempts == 1 && kept.nextAttemptAt == nil)
        #expect(kept.lastError == Recording.againErrorPrefix + "x")
        #expect(kept.result != nil)
    }

    /// Deleted just as the engine was to load it. The recording waits for a model like any other, and needs no click then.
    @Test func aModelThatWentMissingIsWaitedFor() async throws {
        let id = try add()
        _ = try await run(id, ending: .failure(.failed("The transcription model is not installed. Download it in Settings.")))
        let later = Self.now.addingTimeInterval(1_000)
        let waiting = try await run(id, ending: .failure(.crashed), at: later, hasModel: false)
        #expect(waiting.recording.status == .queued && waiting.recording.attempts == 1 && waiting.told.isEmpty)
        let result = MeetingResult(segments: [], speakers: [], modelID: "m", embeddingModelID: "e")
        #expect(try await run(id, ending: .success(.meeting(result)), at: later).recording.status == .done)
    }

    @Test func anAnswerToAnotherQuestionIsNotAskedForAgain() async throws {
        let (failed, _) = try await run(try add(), ending: .success(.installed))
        #expect(failed.status == .failed && failed.attempts == 1 && failed.nextAttemptAt == nil)
        #expect(failed.lastError == "Unexpected engine result.")
    }
}

@Suite struct RecordingFlowTests {
    @Test func happyPath() {
        var flow = RecordingFlow()
        #expect(flow.send(.startRequested) == [.startCapture])
        #expect(flow.send(.started) == [])
        #expect(flow.send(.pauseRequested) == [.pauseCapture])
        #expect(flow.send(.resumeRequested) == [.resumeCapture])
        #expect(flow.send(.stopRequested) == [.stopCapture])
        #expect(flow.send(.stopped) == [.finishRecording])
        #expect(flow.state == .idle)
    }

    @Test func lostCaptureStillSavesWhatWasRecorded() {
        var flow = RecordingFlow()
        _ = flow.send(.startRequested)
        _ = flow.send(.started)
        #expect(flow.send(.captureLost("Mic disconnected")) == [.notify("Mic disconnected"), .stopCapture])
        #expect(flow.send(.stopped) == [.finishRecording])
    }

    /// The disk can be full before all devices run, and that is told only once.
    @Test func captureLostWhileStartingStopsToo() {
        var flow = RecordingFlow()
        _ = flow.send(.startRequested)
        #expect(flow.send(.captureLost("Disk full")) == [.notify("Disk full"), .stopCapture])
        #expect(flow.send(.started) == [])
        #expect(flow.send(.stopped) == [.finishRecording])
    }

    @Test func ignoresInvalidEvents() {
        var flow = RecordingFlow()
        #expect(flow.send(.pauseRequested) == [])
        #expect(flow.state == .idle)
    }
}

@Suite struct TranscriptRendererTests {
    @Test func rendersNamesUnknownSpeakersAndMergesLines() {
        let ana = UUID()
        var recording = makeRecording(status: .done)
        recording.duration = 18 * 60
        let result = MeetingResult(
            segments: [
                Segment(start: 4, end: 6, text: "다들 들어오셨죠?", speaker: 0, track: .mic),
                Segment(start: 6.5, end: 8, text: "시작할게요.", speaker: 0, track: .mic),
                Segment(start: 12, end: 14, text: "네.", speaker: 1, track: .system),
            ],
            speakers: [
                Speaker(index: 0, personID: ana, unknownNumber: nil, embedding: [], talkTime: 3.5),
                Speaker(index: 1, personID: nil, unknownNumber: 1, embedding: [], talkTime: 2),
            ],
            modelID: "m",
            embeddingModelID: "e"
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let markdown = TranscriptRenderer.markdown(
            for: recording,
            result: result,
            names: [ana: "지수"],
            languageName: "한국어",
            calendar: calendar
        )
        #expect(markdown.contains("# Daily standup"))
        #expect(markdown.contains("1970-01-01 00:00~00:18 · 18 min · Hybrid · 한국어"))
        #expect(markdown.contains("People: 지수, Speaker 1"))
        #expect(markdown.contains("[00:00:04] **지수**: 다들 들어오셨죠? 시작할게요."))
        #expect(markdown.contains("[00:00:12] **Speaker 1**: 네."))
    }

    /// A matched person who was later deleted becomes a new "Speaker N", never a number already used.
    @Test func deletedPersonGetsAFreshSpeakerNumber() {
        let gone = UUID()
        let result = MeetingResult(
            segments: [
                Segment(start: 0, end: 2, text: "안녕하세요.", speaker: 0, track: .mic),
                Segment(start: 3, end: 4, text: "네.", speaker: 1, track: .mic),
            ],
            speakers: [
                Speaker(index: 0, personID: gone, unknownNumber: nil, embedding: [], talkTime: 2),
                Speaker(index: 1, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1),
            ],
            modelID: "m",
            embeddingModelID: "e"
        )
        let markdown = TranscriptRenderer.markdown(for: makeRecording(status: .done), result: result, names: [:], languageName: "한국어")
        #expect(markdown.contains("People: Speaker 2, Speaker 1"))
        #expect(markdown.contains("**Speaker 2**: 안녕하세요."))
        #expect(result.speakers.map { TranscriptRenderer.number(of: $0, in: result, names: [:]) } == [2, 1])
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// File names are capped at 255 bytes; a long Korean title is shortened, leaving room for " 2".
    @Test func longTitlesStillGiveAValidFileName() {
        var recording = makeRecording()
        recording.title = String(repeating: "회의록", count: 40)
        let name = FileNameTemplate.standard.fileName(for: recording, languageName: "한국어", language: .korean, calendar: utc)
        #expect(name.utf8.count <= 240)
        #expect(name.hasSuffix(".md"))
        #expect(name.contains("회의록회의록"))
    }

    @Test func fileNamesAreSafeAndUnique() {
        var recording = makeRecording()
        recording.title = "1:1 / Minji"
        let name = FileNameTemplate.standard.fileName(for: recording, languageName: "Korean", language: .english, calendar: utc)
        #expect(name == "1970-01-01 1-1 - Minji.md")
        let taken: Set<String> = ["/f/a.md", "/f/a 2.md"]
        let url = FileNaming.unique("a.md", in: URL(fileURLWithPath: "/f")) { taken.contains($0.path) }
        #expect(url.path == "/f/a 3.md")
    }

    @Test func fileNamesAreBuiltFromPickedPieces() {
        var recording = makeRecording(status: .done, startedAt: Date(timeIntervalSince1970: 11 * 3600 + 5 * 60))
        recording.title = "주간 데이터 회의"
        recording.duration = 35 * 60
        recording.attendeeIDs = [UUID(), UUID()]
        let template = FileNameTemplate([.date, .weekday, .range, .meeting, .people, .text("회의록")])
        let name = template.fileName(for: recording, languageName: "한국어", language: .korean, calendar: utc)
        #expect(name == "1970-01-01 목 1105~1140 주간 데이터 회의 3명 회의록.md")
        #expect(FileNameTemplate(stored: template.stored) == template)
        #expect(FileNameTemplate(stored: nil) == .standard)
        #expect(FileNameTemplate(stored: "{start} {mode} {language}").fileName(
            for: recording, languageName: "한국어", language: .korean, calendar: utc) == "1105 하이브리드 한국어.md")
        #expect(FileNameTemplate([]).fileName(for: recording, languageName: "", language: .korean, calendar: utc) == "Meeting.md")
    }
}

@Suite struct ExporterTests {
    @Test func writesOnlyAFileAsTactLeftIt() throws {
        let temp = try #require(FileManager.default.temporaryDirectory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let folder = URL(fileURLWithPath: temp).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var recording = makeRecording(status: .done)
        let exporter = TranscriptExporter()
        let first = try exporter.export(markdown: "one\n", recording: recording, fileName: "a.md", folder: folder)
        guard case .written(let path, let hash) = first else {
            Issue.record("expected a write")
            return
        }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "one\n\n<!-- tact-id: \(recording.id.uuidString.lowercased()) -->\n")
        recording.exportPath = path
        recording.exportHash = hash
        recording.exportBookmark = FileFinder.bookmark(for: path)
        let rewritten = try exporter.export(markdown: "two", recording: recording, fileName: "a.md", folder: folder)
        guard case .written(path, let second) = rewritten else {
            Issue.record("expected a rewrite in place")
            return
        }
        // Each write is a new file on disk, so a new bookmark.
        recording.exportHash = second
        recording.exportBookmark = FileFinder.bookmark(for: path)

        // Edited outside Tact: left alone.
        try "user edit".write(toFile: path, atomically: false, encoding: .utf8)
        #expect(try exporter.export(markdown: "three", recording: recording, fileName: "a.md", folder: folder) == .leftAlone(path: path))

        // Renamed outside Tact: followed, and left alone.
        let moved = folder.appendingPathComponent("renamed.md").path
        try FileManager.default.moveItem(atPath: path, toPath: moved)
        #expect(try exporter.export(markdown: "three", recording: recording, fileName: "a.md", folder: folder) == .leftAlone(path: moved))

        // Gone: not made again.
        try FileManager.default.removeItem(atPath: moved)
        #expect(try exporter.export(markdown: "three", recording: recording, fileName: "a.md", folder: folder) == .missing)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}

@Suite struct VoicePartsTests {
    private func line(_ start: Double, _ end: Double, speaker: Int, quality: Float? = 0.9) -> Segment {
        Segment(start: start, end: end, text: "t", speaker: speaker, track: .mic, quality: quality)
    }

    @Test func flagsShortNoisyAndOverlappingParts() {
        let result = MeetingResult(
            segments: [
                line(0, 10, speaker: 0),
                line(10, 12, speaker: 0),
                line(12, 22, speaker: 0, quality: 0.2),
                line(30, 40, speaker: 0),
                line(35, 38, speaker: 1),
                line(50, 60, speaker: 0, quality: nil),
            ],
            speakers: [],
            modelID: "m",
            embeddingModelID: "e"
        )
        let parts = VoiceParts.parts(of: 0, in: result) { $0 == 1 ? "Ana" : "?" }
        #expect(parts.map(\.problem) == [nil, .tooShort, .noisy, .overlapping("Ana"), nil])
        #expect(VoiceParts.seconds(parts.filter(\.isClear)) == 20)
    }

    @Test func picksTheLongestClearPartsUpToEnough() {
        // Twenty clear parts of 3 to 22 s, every fifth one noisy.
        var segments: [Segment] = []
        for index in 0..<20 {
            let start = Double(index) * 30
            let quality: Float = index % 5 == 4 ? 0.2 : 0.9
            segments.append(line(start, start + 3 + Double(index), speaker: 0, quality: quality))
        }
        let result = MeetingResult(
            segments: segments,
            speakers: [],
            modelID: "m",
            embeddingModelID: "e"
        )
        let parts: [VoicePart] = VoiceParts.parts(of: 0, in: result) { _ in "?" }
        let chosen: Set<Int> = VoiceParts.pick(parts)
        let picked: [VoicePart] = parts.filter { chosen.contains($0.id) }
        #expect(picked.allSatisfy { $0.isClear })
        #expect(picked.count <= VoiceParts.pickedParts)
        #expect(VoiceParts.seconds(picked) >= VoiceParts.picked)
        // The longest clear one is always in.
        #expect(picked.contains { $0.range.duration == 21 })
        #expect(VoiceParts.pick([]).isEmpty)
    }

    @Test func strengthGrowsWithSeconds() {
        #expect(VoiceStrength(seconds: 0) == .none)
        #expect(VoiceStrength(seconds: 12) == .learning)
        #expect(VoiceStrength(seconds: 45) == .good)
        #expect(VoiceStrength(seconds: 200) == .strong)
    }
}
