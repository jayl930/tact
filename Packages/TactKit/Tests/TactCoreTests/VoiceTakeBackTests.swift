import Foundation
import Testing
@testable import TactCore
@testable import TactEngineKit

/// Hears a voice in any parts.
private struct ListeningEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        guard case .embedParts(let job) = job else {
            throw EngineError.crashed
        }
        let seconds = job.parts.reduce(0) { $0 + $1.duration }
        return .voice(VoiceEmbedding(embedding: [1, 0], embeddingModelID: "e", seconds: seconds))
    }
}

/// What was learned of a voice from a note, when it turns out to be someone else's.
@MainActor
@Suite struct VoiceTakeBackTests {
    private let library: Library
    private let teacher: VoiceTeacher
    private let queue: ProcessingQueue
    private let kim = Person(name: "민준", colorIndex: 0)
    private let lee = Person(name: "서윤", colorIndex: 1)

    init() throws {
        let library = try Library(db: AppDatabase.inMemory())
        self.library = library
        teacher = VoiceTeacher(library: library, engine: ListeningEngine(),
                               sourcesDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                               language: { .korean }, copyAudio: { _, _ in 600 })
        queue = ProcessingQueue(library: library, engine: ListeningEngine()) { nil }
        try library.save(kim)
        try library.save(lee)
    }

    /// Nobody in it has a name yet. Each speaker says as many lines of 6 seconds as told.
    private func note(_ lines: [Int]) throws -> Recording.ID {
        var segments: [Segment] = []
        for (index, count) in lines.enumerated() {
            for _ in 0..<count {
                let start = Double(segments.count) * 10
                segments.append(Segment(start: start, end: start + 6, text: "말", speaker: index, track: .mic, quality: 0.9))
            }
        }
        var recording = Recording(title: "회의", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "ko", folderID: nil,
                                  attendeeIDs: [], audioDirectory: "/tmp/none-\(UUID())", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(segments: segments, speakers: lines.enumerated().map { index, count in
            Speaker(index: index, personID: nil, unknownNumber: index + 1, embedding: [], talkTime: Double(count * 6))
        }, modelID: "m", embeddingModelID: "e")
        try library.save(recording)
        return recording.id
    }

    private func name(_ speaker: Int, in note: Recording.ID, as person: Person?, insteadOf old: Person? = nil) async throws {
        _ = try queue.relabel(note, speaker: speaker, as: person?.id, languageName: "")
        teacher.named(speaker, in: note, insteadOf: old?.id)
        await teacher.finishLessons(of: note)
    }

    @Test func withoutItsAudioAVoiceGoesToTheNewName() async throws {
        let note = try note([5])
        try await name(0, in: note, as: kim)
        let clip = try #require(library.clips(of: kim.id).first)
        try library.update(note) { $0.audioDeleted = true }
        try await name(0, in: note, as: lee, insteadOf: kim)
        #expect(library.clips(of: kim.id).isEmpty)
        #expect(library.clips(of: lee.id).map(\.id) == [clip.id])
        // Nobody to give it to: it can't be learned again, so it stays.
        try await name(0, in: note, as: nil, insteadOf: lee)
        #expect(library.clips(of: lee.id).map(\.id) == [clip.id])
    }

    @Test func splitVoicesAreLearnedAgainFromTheOneThatKeepsTheName() async throws {
        let note = try note([3, 5])
        try await name(0, in: note, as: kim)
        try await name(1, in: note, as: kim)
        // Three lines: it was learned from the first voice, and one sample is enough.
        #expect(library.clips(of: kim.id).map(\.parts) == [3])
        let group = try #require(library.recording(note)?.result?.group(of: 0))
        #expect(group.main.index == 1)
        try queue.split(note, speaker: group.main.index, languageName: "")
        teacher.wasSplit(group, in: note)
        await teacher.finishLessons(of: note)
        #expect(library.clips(of: kim.id).map(\.parts) == [5])
        try await name(0, in: note, as: lee)
        #expect(library.clips(of: lee.id).map(\.parts) == [3])
    }

    @Test func aSplitTeachesNothingThatWasNotLearnedOrCannotBeLearnedAgain() async throws {
        let note = try note([3, 5])
        try await name(0, in: note, as: kim)
        try await name(1, in: note, as: kim)
        try library.update(note) { $0.audioDeleted = true }
        let group = try #require(library.recording(note)?.result?.group(of: 0))
        try queue.split(note, speaker: group.main.index, languageName: "")
        teacher.wasSplit(group, in: note)
        #expect(library.clips(of: kim.id).map(\.parts) == [3])

        try library.forgetVoice(of: kim.id, from: note)
        try library.update(note) { $0.audioDeleted = false }
        teacher.wasSplit(group, in: note)
        await teacher.finishLessons(of: note)
        #expect(library.voiceClips.isEmpty)
    }

    @Test func aPersonWhoseLastLinesWentToSomeoneElseIsForgotten() async throws {
        let note = try note([3, 5])
        try await name(0, in: note, as: kim)
        try queue.reassign(note, lines: [0], to: .person(lee.id), languageName: "")
        teacher.linesTaken(from: kim.id, in: note)
        #expect(library.clips(of: kim.id).count == 1)
        try queue.reassign(note, lines: [1, 2], to: .person(lee.id), languageName: "")
        teacher.linesTaken(from: kim.id, in: note)
        #expect(library.voiceClips.isEmpty)
    }
}
