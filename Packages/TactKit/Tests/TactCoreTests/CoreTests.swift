import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private func recording(status: Recording.Status = .queued, startedAt: Date = Date(timeIntervalSince1970: 0)) -> Recording {
    var r = Recording(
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
    r.status = status
    return r
}

@Suite struct QueuePolicyTests {
    @Test func picksOldestDueQueuedRecording() {
        var later = recording(startedAt: Date(timeIntervalSince1970: 100))
        let older = recording(startedAt: Date(timeIntervalSince1970: 50))
        var notDue = recording(startedAt: Date(timeIntervalSince1970: 10))
        notDue.nextAttemptAt = Date(timeIntervalSince1970: 1_000)
        later.title = "later"
        let next = QueuePolicy.next(in: [later, older, notDue], now: Date(timeIntervalSince1970: 500))
        #expect(next?.id == older.id)
    }

    @Test func retriesWithBackoffThenFails() {
        var r = recording(status: .processing)
        r.attempts = 1
        let first = QueuePolicy.afterFailure(r, error: "x", now: Date(timeIntervalSince1970: 0))
        #expect(first.status == .queued)
        #expect(first.nextAttemptAt == Date(timeIntervalSince1970: 30))
        r.attempts = QueuePolicy.maxAttempts
        #expect(QueuePolicy.afterFailure(r, error: "x", now: Date()).status == .failed)
    }

    @Test func recoversInterruptedWork() {
        #expect(QueuePolicy.recoverAfterLaunch(recording(status: .processing))?.status == .queued)
        #expect(QueuePolicy.recoverAfterLaunch(recording(status: .recording))?.status == .waiting)
        #expect(QueuePolicy.recoverAfterLaunch(recording(status: .done)) == nil)
    }

    /// Quitting Tact mid-transcription isn't a failure, so it doesn't use up a retry.
    @Test func interruptedAttemptDoesNotCount() {
        var r = recording(status: .processing)
        r.attempts = QueuePolicy.maxAttempts
        #expect(QueuePolicy.recoverAfterLaunch(r)?.attempts == QueuePolicy.maxAttempts - 1)
    }

    @Test func retentionKeepsUntranscribedAudio() {
        let now = Date(timeIntervalSince1970: 40 * 86_400)
        let oldDone = recording(status: .done, startedAt: Date(timeIntervalSince1970: 0))
        let oldFailed = recording(status: .failed, startedAt: Date(timeIntervalSince1970: 0))
        let expired = RetentionPolicy.expiredAudio(in: [oldDone, oldFailed], keepDays: 30, now: now)
        #expect(expired.map(\.id) == [oldDone.id])
        #expect(RetentionPolicy.expiredAudio(in: [oldDone], keepDays: nil, now: now).isEmpty)
        // Recorded long ago, uploaded yesterday.
        #expect(RetentionPolicy.expiredAudio(in: [oldDone], keepDays: 30, now: now) { _ in now.addingTimeInterval(-86_400) }.isEmpty)
    }

    @Test func findsAudioFoldersNoRecordingUses() {
        var kept = recording(status: .done)
        kept.audioDirectory = "/Audio/\(kept.id.uuidString)"
        let orphan = UUID().uuidString
        let found = RetentionPolicy.unusedAudioFolders([kept.id.uuidString, orphan, ".DS_Store", "Notes"], recordings: [kept])
        #expect(found == [orphan])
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

    @Test func ignoresInvalidEvents() {
        var flow = RecordingFlow()
        #expect(flow.send(.pauseRequested) == [])
        #expect(flow.state == .idle)
    }
}

@Suite struct TranscriptRendererTests {
    @Test func rendersNamesUnknownSpeakersAndMergesLines() {
        let ana = UUID()
        var r = recording(status: .done)
        r.duration = 18 * 60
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
        let md = TranscriptRenderer.markdown(for: r, result: result, names: [ana: "지수"], languageName: "한국어", calendar: calendar)
        #expect(md.contains("# Daily standup"))
        #expect(md.contains("1970-01-01 00:00 · 18 min · Hybrid · 한국어"))
        #expect(md.contains("People: 지수, Speaker 1"))
        #expect(md.contains("[00:00:04] **지수**: 다들 들어오셨죠? 시작할게요."))
        #expect(md.contains("[00:00:12] **Speaker 1**: 네."))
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
        let md = TranscriptRenderer.markdown(for: recording(status: .done), result: result, names: [:], languageName: "한국어")
        #expect(md.contains("People: Speaker 2, Speaker 1"))
        #expect(md.contains("**Speaker 2**: 안녕하세요."))
        #expect(result.speakers.map { TranscriptRenderer.number(of: $0, in: result, names: [:]) } == [2, 1])
    }

    /// File names are capped at 255 bytes; a long Korean title is shortened, leaving room for " 2".
    @Test func longTitlesStillGiveAValidFileName() {
        let title = String(repeating: "회의록", count: 40)
        let name = FileNaming.fileName(title: title, date: Date(timeIntervalSince1970: 0))
        #expect(name.utf8.count <= 240)
        #expect(name.hasSuffix(".md"))
        #expect(name.contains("회의록회의록"))
    }

    @Test func fileNamesAreSafeAndUnique() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let name = FileNaming.fileName(title: "1:1 / Minji", date: Date(timeIntervalSince1970: 0), calendar: calendar)
        #expect(name == "1970-01-01 1-1 - Minji.md")
        let taken: Set<String> = ["/f/a.md", "/f/a 2.md"]
        let url = FileNaming.unique("a.md", in: URL(fileURLWithPath: "/f")) { taken.contains($0.path) }
        #expect(url.path == "/f/a 3.md")
    }
}

@Suite struct ExporterTests {
    @Test func doesNotOverwriteUserEdits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var r = recording(status: .done)
        let exporter = TranscriptExporter()
        guard case .written(let path, let hash) = try exporter.export(markdown: "one", recording: r, folder: folder) else {
            Issue.record("expected a write")
            return
        }
        r.exportPath = path
        r.exportHash = hash
        #expect(try exporter.export(markdown: "two", recording: r, folder: folder) == .written(path: path, hash: TranscriptExporter.hash(Data("two".utf8))))
        try "user edit".write(toFile: path, atomically: true, encoding: .utf8)
        r.exportHash = TranscriptExporter.hash(Data("two".utf8))
        #expect(try exporter.export(markdown: "three", recording: r, folder: folder) == .editedByUser(path: path))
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

    @Test func strengthGrowsWithSeconds() {
        #expect(VoiceStrength(seconds: 0) == .none)
        #expect(VoiceStrength(seconds: 12) == .learning)
        #expect(VoiceStrength(seconds: 45) == .good)
        #expect(VoiceStrength(seconds: 200) == .strong)
    }
}
