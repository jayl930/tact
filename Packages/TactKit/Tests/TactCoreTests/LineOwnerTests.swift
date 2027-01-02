import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// The queue here only writes files; nothing is transcribed.
private struct NoEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.cancelled
    }
}

private func speaker(_ index: Int, _ person: UUID? = nil, talk: Double, number: Int? = nil, joined: Int? = nil) -> Speaker {
    var speaker = Speaker(index: index, personID: person, unknownNumber: number, embedding: [1, 0], talkTime: talk)
    speaker.joined = joined
    return speaker
}

/// Lines of 4 seconds, one every 10.
private func result(_ speakers: [Speaker], lines: [Int], system: Set<Int> = []) -> MeetingResult {
    let segments = lines.enumerated().map { position, speaker in
        Segment(start: Double(position) * 10, end: Double(position) * 10 + 4, text: "line \(position)", speaker: speaker,
                track: system.contains(speaker) ? .system : .mic)
    }
    return MeetingResult(segments: segments, speakers: speakers, modelID: "m", embeddingModelID: "e")
}

/// Giving a paragraph to someone else, while the rest of its speaker's lines stay theirs.
@Suite struct LineOwnerTests {
    private let kim = UUID(), lee = UUID()

    @Test func linesGoToThePersonsVoiceOnTheirTrack() {
        let before = result([speaker(0, kim, talk: 8), speaker(1, lee, talk: 4)], lines: [0, 1, 0])
        let after = before.reassigning([2], to: .person(lee))
        #expect(after.segments.map(\.speaker) == [0, 1, 1])
        #expect(after.speakers.map(\.talkTime) == [4, 8])
        // Lee was only found by Tact so far. Now the user said it.
        #expect(after.speakers.map(\.named) == [nil, true])
        #expect(after.edited == true)
    }

    /// Their voice on the Mac's side keeps to its own audio file.
    @Test func aVoiceNeverGetsLinesOfAnotherTrack() throws {
        let before = result([speaker(0, kim, talk: 12), speaker(1, lee, talk: 4)], lines: [0, 1, 0, 0], system: [1])
        let after = before.reassigning([0, 2], to: .person(lee))
        #expect(after.segments.map(\.speaker) == [2, 1, 2, 0])
        let added = try #require(after.speakers.last)
        #expect(added.index == 2)
        #expect(added.personID == lee)
        #expect(added.embedding.isEmpty)
        #expect(added.talkTime == 8)
        #expect(added.named == true)
        #expect(added.joined == nil)
        #expect(after.group(of: 1)?.voices.count == 2)
    }

    @Test func linesOfBothTracksEachGetAVoice() {
        let before = result([speaker(0, talk: 8), speaker(1, talk: 8)], lines: [0, 1, 0, 1], system: [1])
        let after = before.reassigning([0, 1], to: .person(kim))
        #expect(after.segments.map(\.speaker) == [2, 3, 0, 1])
        #expect(after.group(of: 2)?.voices.map(\.index) == [2, 3])
    }

    @Test func aPersonWhoWasNotHeardYetIsAdded() {
        let after = result([speaker(0, kim, talk: 8)], lines: [0, 0]).reassigning([1], to: .person(lee))
        #expect(after.segments.map(\.speaker) == [0, 1])
        #expect(after.speakers.map(\.personID) == [kim, lee])
    }

    @Test func linesGoToASpeakerNobodyNamed() {
        let before = result([speaker(0, kim, talk: 8), speaker(1, talk: 4, number: 1)], lines: [0, 1, 0])
        let after = before.reassigning([2], to: .speaker(1))
        #expect(after.segments.map(\.speaker) == [0, 1, 1])
        #expect(after.speakers[1].personID == nil)
        #expect(after.speakers[1].named == nil)
    }

    /// The new voice has no person to say whose it is, so it is joined to the speaker.
    @Test func aSpeakerNobodyNamedStaysOneOnBothTracks() {
        let before = result([speaker(0, kim, talk: 8), speaker(1, talk: 4, number: 1)], lines: [0, 1, 0], system: [1])
        let after = before.reassigning([2], to: .speaker(1))
        #expect(after.segments.map(\.speaker) == [0, 1, 2])
        #expect(after.speakers[2].joined == 1)
        #expect(after.speakers[2].personID == nil)
        #expect(after.groups.count == 2)
        #expect(after.group(of: 2)?.main.index == 1)
        #expect(Transcript.paragraphs(after).map(\.lines) == [[0], [1, 2]])
    }

    @Test func aSpeakerWithoutLinesLeftIsGone() {
        // Speaker 2 had no lines before either, which is not this change's to clear up.
        let before = result([speaker(0, kim, talk: 4), speaker(1, lee, talk: 4), speaker(2, talk: 0)], lines: [0, 1])
        let after = before.reassigning([1], to: .person(kim))
        #expect(after.speakers.map(\.index) == [0, 2])
        #expect(after.speakers[0].talkTime == 8)
    }

    @Test func theVoicesOfASpeakerWhoIsGoneStayTogether() {
        let before = result([speaker(0, talk: 4, number: 1), speaker(1, talk: 4, joined: 0), speaker(2, talk: 8, joined: 0),
                             speaker(3, kim, talk: 4)], lines: [0, 1, 2, 2, 3])
        let after = before.reassigning([0], to: .person(kim))
        #expect(after.speakers.map(\.index) == [1, 2, 3])
        #expect(after.speakers.map(\.joined) == [2, nil, nil])
        // Still "Speaker 1".
        #expect(after.speakers[1].unknownNumber == 1)
        #expect(after.groups.count == 2)
    }

    @Test func talkTimeNeverGoesBelowNothing() {
        let after = result([speaker(0, kim, talk: 1), speaker(1, lee, talk: 4)], lines: [0, 1, 0]).reassigning([2], to: .person(lee))
        #expect(after.speakers.map(\.talkTime) == [0, 8])
    }

    /// Given to the one who talks before and after it, a paragraph is read as part of theirs.
    @Test func theParagraphMergesWithItsNeighbours() {
        let before = result([speaker(0, kim, talk: 8), speaker(1, lee, talk: 8)], lines: [0, 1, 0, 1])
        #expect(Transcript.paragraphs(before).count == 4)
        let after = before.reassigning([1], to: .person(kim))
        #expect(Transcript.paragraphs(after).map(\.lines) == [[0, 1, 2], [3]])
    }

    @Test func nothingChangesWithoutSuchLinesOrSuchASpeaker() {
        let before = result([speaker(0, kim, talk: 4), speaker(1, lee, talk: 4)], lines: [0, 1])
        #expect(before.reassigning([], to: .person(lee)) == before)
        #expect(before.reassigning([0, 7], to: .person(lee)) == before)
        #expect(before.reassigning([0], to: .speaker(9)) == before)
        // Theirs already.
        #expect(before.reassigning([0], to: .person(kim)) == before)
        #expect(before.reassigning([0], to: .speaker(0)) == before)
    }
}

/// A line's place among one speaker's paragraphs.
@Suite struct SpeakerParagraphTests {
    private let kim = UUID()

    /// Speakers 0 and 2 are Kim; lines 0, 2, 3 and 5 are theirs.
    private var meeting: MeetingResult {
        result([speaker(0, kim, talk: 12), speaker(1, talk: 8), speaker(2, kim, talk: 4)], lines: [0, 1, 0, 2, 1, 0])
    }

    @Test func onlyOneSpeakersParagraphsAreLeft() throws {
        let group = try #require(meeting.group(of: 2))
        let theirs = Transcript.paragraphs(Transcript.paragraphs(meeting), of: group)
        #expect(theirs.map(\.lines) == [[0], [2, 3], [5]])
    }

    @Test func aLineLeadsToItsParagraphOrTheNextOne() throws {
        let group = try #require(meeting.group(of: 1))
        let theirs = Transcript.paragraphs(Transcript.paragraphs(meeting), of: group)
        #expect(theirs.map(\.lines) == [[1], [4]])
        #expect(Transcript.paragraph(atOrAfter: 0, in: theirs) == 0)
        #expect(Transcript.paragraph(atOrAfter: 1, in: theirs) == 0)
        #expect(Transcript.paragraph(atOrAfter: 2, in: theirs) == 1)
        #expect(Transcript.paragraph(atOrAfter: 4, in: theirs) == 1)
        // Nothing comes after it: the last one.
        #expect(Transcript.paragraph(atOrAfter: 5, in: theirs) == 1)
        #expect(Transcript.paragraph(atOrAfter: 0, in: []) == nil)
    }
}

@MainActor
@Suite struct ReassignInLibraryTests {
    private func recording(_ title: String, in library: Library) throws -> Recording {
        let recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson, language: "en",
                                  folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        try library.save(recording)
        return recording
    }

    @Test func theFileSaysWhoSaidIt() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try library.save(Folder(name: "Transcripts", path: folder.path, position: 0))
        let kim = Person(name: "Kim", colorIndex: 0)
        try library.save(kim)
        let id = try recording("Standup", in: library).id
        try library.update(id) {
            $0.status = .done
            $0.result = result([speaker(0, talk: 8, number: 1)], lines: [0, 0])
        }
        let queue = ProcessingQueue(library: library, engine: NoEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        var changes = 0
        queue.onChange = { _, _ in changes += 1 }

        #expect(try queue.reassign(id, lines: [1], to: .person(kim.id), languageName: "English"))
        #expect(changes == 1)
        let path = try #require(library.recording(id)?.exportPath)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        #expect(text.contains("**Speaker 1**: line 0"))
        #expect(text.contains("**Kim**: line 1"))

        // Lines it doesn't have change nothing.
        #expect(try queue.reassign(id, lines: [5], to: .person(kim.id), languageName: "English"))
        #expect(changes == 1)

        // A file the user changed is left alone; the transcript in Tact still follows.
        try "mine".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(try !queue.reassign(id, lines: [0], to: .person(kim.id), languageName: "English"))
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "mine")
        #expect(library.recording(id)?.result?.speakers.map(\.personID) == [kim.id])
    }

    @Test func onlyThatPersonsVoiceFromThatTranscriptIsForgotten() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let kim = Person(name: "Kim", colorIndex: 0), lee = Person(name: "Lee", colorIndex: 1)
        try library.save(kim)
        try library.save(lee)
        let first = try recording("First", in: library).id
        let second = try recording("Second", in: library).id
        for (person, source) in [(kim, first), (kim, second), (lee, first)] {
            try library.save(VoiceClip(personID: person.id, source: "x", duration: 20, embedding: [1, 0], embeddingModelID: "e", recordingID: source))
        }
        try library.save(VoiceClip(personID: kim.id, source: "file", duration: 20, embedding: [1, 0], embeddingModelID: "e"))

        try library.forgetVoice(of: kim.id, from: first)
        #expect(!library.learnedVoice(of: kim.id, from: first))
        #expect(library.learnedVoice(of: kim.id, from: second))
        #expect(library.learnedVoice(of: lee.id, from: first))
        #expect(library.clips(of: kim.id).count == 2)
        library.reload()
        #expect(library.voiceClips.count == 3)
    }
}
