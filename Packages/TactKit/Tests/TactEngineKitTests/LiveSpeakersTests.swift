import Foundation
import Testing
@testable import TactEngineKit

@Suite struct LiveSpeakersTests {
    private static let ana: [Float] = [1, 0, 0]
    private static let ben: [Float] = [0, 1, 0]
    private static let cleo: [Float] = [0, 0, 1]

    private func print(_ person: UUID, _ embedding: [Float], model: String = "m") -> Voiceprint {
        Voiceprint(personID: person, embedding: embedding, embeddingModelID: model)
    }

    /// A unit vector this similar to `ana`, the rest of it towards `other`.
    private func like(_ similarity: Float, _ other: [Float] = Self.cleo) -> [Float] {
        let rest = (1 - similarity * similarity).squareRoot()
        return zip(Self.ana, other).map { $0 * similarity + $1 * rest }
    }

    // MARK: Parts

    @Test(arguments: [
        (0.5, [0.0]), (2, [0]), (2.03, [0, 0.53]), (2.25, [0, 0.75]), (2.29, [0, 0.75]), (2.4, [0, 0.75, 0.9]),
        (3, [0, 0.75, 1.5]), (3.7, [0, 0.75, 1.5, 2.2]),
    ] as [(Double, [Double])])
    func partsOverlapAndTheLastEndsWithThePiece(seconds: Double, starts: [Double]) {
        let parts = LiveSpeakers.parts(ofPieceLasting: seconds)
        #expect(parts.count == starts.count)
        for (part, start) in zip(parts, starts) {
            #expect(abs(part.start - start) < 1e-9)
            #expect(abs(part.duration - (seconds > 2 ? 1.5 : seconds)) < 1e-9)
            #expect(part.end <= seconds)
        }
    }

    // MARK: Speakers

    @Test func mostPartsDecide() {
        var speakers = LiveSpeakers()
        #expect(speakers.add([Self.ana, Self.ana, Self.ana], seconds: 3).speaker == 0)
        #expect(speakers.add([Self.ben, Self.ben, Self.ana], seconds: 3).speaker == 1)
        #expect(speakers.add([Self.ben, Self.ana, Self.ana], seconds: 3).speaker == 0)
        // Only the parts that won were added: neither voice has anything of the other.
        #expect(speakers.add([like(0.31, [0, -1, 0])], seconds: 1).speaker == 0)
        #expect(speakers.add([[-0.95, 0.31, 0]], seconds: 1).speaker == 1)
    }

    @Test func aNewVoiceHasToBeatEveryKnownOne() {
        var speakers = LiveSpeakers()
        #expect(speakers.add([Self.ana, Self.ana], seconds: 2.25).speaker == 0)
        #expect(speakers.add([Self.ben, Self.ana], seconds: 2.25).speaker == 0)
        #expect(speakers.add([Self.ben, Self.ben, Self.ana], seconds: 3).speaker == 1)
        // Two known ones alike: the first heard in the piece.
        #expect(speakers.add([Self.ben, Self.ana], seconds: 2.25).speaker == 1)
        #expect(speakers.add([Self.ana, Self.ben], seconds: 2.25).speaker == 0)
        #expect(speakers.add([Self.cleo, Self.ben, Self.cleo, Self.ben], seconds: 3.7).speaker == 1)
    }

    @Test func twoSimilarVoicesGoToTheNearer() {
        var speakers = LiveSpeakers()
        #expect(speakers.add([Self.ana], seconds: 2).speaker == 0)
        #expect(speakers.add([like(0.29)], seconds: 2).speaker == 1)
        #expect(speakers.add([like(0.9)], seconds: 1).speaker == 0)
        #expect(speakers.add([like(0.5)], seconds: 1).speaker == 1)
    }

    @Test func aPieceWithOnePartGoesByAllOfIt() {
        var speakers = LiveSpeakers()
        #expect(speakers.add([Self.ana], seconds: 2).speaker == 0)
        #expect(speakers.add([like(0.31)], seconds: 2).speaker == 0)
        #expect(speakers.add([Self.ben], seconds: 2).speaker == 1)
    }

    @Test func aShortPieceTakesANearVoiceOrTheOneBefore() {
        var speakers = LiveSpeakers()
        // The first of all has nobody to go to, and starts no voice.
        #expect(speakers.add([Self.ben], seconds: 1.9).speaker == nil)
        #expect(speakers.add([Self.ana], seconds: 2).speaker == 0)
        #expect(speakers.add([Self.ben], seconds: 2).speaker == 1)
        #expect(speakers.add([like(0.31)], seconds: 1).speaker == 0)
        #expect(speakers.add([Self.cleo], seconds: 1).speaker == 0)
        #expect(speakers.add([Self.ben], seconds: 1).speaker == 1)
        #expect(speakers.add([Self.cleo], seconds: 1).speaker == 1)
    }

    @Test func aShortPieceAddsNothingToAVoice() {
        var speakers = LiveSpeakers()
        #expect(speakers.add([Self.ana], seconds: 2).speaker == 0)
        for _ in 0..<50 {
            #expect(speakers.add([like(0.35)], seconds: 1.9).speaker == 0)
        }
        #expect(speakers.add([like(0.29)], seconds: 2).speaker == 1)
    }

    @Test func longerPiecesCountMoreInAVoice() {
        var speakers = LiveSpeakers()
        _ = speakers.add([Self.ana], seconds: 2)
        // As long as nine of the first: the voice is now mostly this.
        _ = speakers.add([[Float]](repeating: like(0.4), count: LiveSpeakers.parts(ofPieceLasting: 18).count), seconds: 18)
        #expect(speakers.add([Self.ana], seconds: 2).speaker == 0)
        #expect(speakers.add([like(-0.6)], seconds: 1).speaker == 0)
        #expect(speakers.add([like(-0.6)], seconds: 2).speaker == 0)
    }

    @Test func aPieceWithoutItsVoiceGetsTheSpeakerBefore() {
        var speakers = LiveSpeakers()
        #expect(speakers.add([], seconds: 5).speaker == nil)
        #expect(speakers.add([Self.ana], seconds: 2).speaker == 0)
        #expect(speakers.add([], seconds: 5).speaker == 0)
        #expect(speakers.add([Self.ben], seconds: 5).speaker == 0)
        #expect(speakers.add([Self.ben, [0, 0, 0]], seconds: 2.25).speaker == 0)
        #expect(speakers.add([Self.ben], seconds: 2).speaker == 1)
    }

    // MARK: Names

    @Test func aVoiceIsNamedFromAHalfOn() {
        let person = UUID()
        var far = LiveSpeakers(voiceprints: [print(person, Self.ana)])
        #expect(far.add([like(0.49)], seconds: 2).namings.isEmpty)
        var near = LiveSpeakers(voiceprints: [print(person, Self.ana)])
        #expect(near.add([like(0.51)], seconds: 2).namings == [.init(speaker: 0, person: person)])
        // Told once.
        #expect(near.add([like(0.51)], seconds: 2).namings.isEmpty)
        #expect(near.add([Self.ana], seconds: 1).namings.isEmpty)
    }

    @Test func aNameIsTakenBackAndGivenToAnother() {
        let person = UUID()
        var speakers = LiveSpeakers(voiceprints: [print(person, Self.ana)])
        #expect(speakers.add([like(0.55)], seconds: 2).namings == [.init(speaker: 0, person: person)])
        // Someone nearer to the print, and too far from the first voice to be them.
        let second = speakers.add([like(0.6, [0, 0, -1])], seconds: 2)
        #expect(second.speaker == 1)
        #expect(second.namings == [.init(speaker: 0, person: nil), .init(speaker: 1, person: person)])

        var alone = LiveSpeakers(voiceprints: [print(person, Self.ana)])
        #expect(alone.add([like(0.55)], seconds: 2).namings == [.init(speaker: 0, person: person)])
        let parts = LiveSpeakers.parts(ofPieceLasting: 8).count
        #expect(alone.add([[Float]](repeating: like(0.3), count: parts), seconds: 8).namings == [.init(speaker: 0, person: nil)])
    }

    @Test func onlyExpectedPeopleWithPrintsOfThisModelAreEligible() {
        let (ana, ben) = (UUID(), UUID())
        let prints = [print(ana, Self.ana), print(ben, Self.ben), print(ben, Self.ben, model: "old")]
        #expect(VoiceMatching.eligible(prints, modelID: "m", expected: []) == Array(prints[0..<2]))
        #expect(VoiceMatching.eligible(prints, modelID: "m", expected: [ben, UUID()]) == [prints[1]])
        var speakers = LiveSpeakers(voiceprints: VoiceMatching.eligible(prints, modelID: "m", expected: [ben]))
        #expect(speakers.add([Self.ana], seconds: 2).namings.isEmpty)
        #expect(speakers.add([Self.ben], seconds: 2).namings == [.init(speaker: 1, person: ben)])
    }
}

@Suite struct LiveCaptionsTests {
    private let speaker = LiveSpeaker(session: UUID(), track: .system, index: 0)
    private let person = UUID()
    private let line = LiveLine(track: .system, start: 1, end: 2, text: "네")

    private func spoken(_ line: LiveLine) -> LiveLine {
        var line = line
        line.speaker = speaker
        return line
    }

    @Test func aLineCarriesASpeakerThatIsKnown() {
        var captions = LiveCaptions()
        captions.expectVoice(of: line.id)
        #expect(captions.add(speaker, of: line.id).isEmpty)
        #expect(captions.add(line) == [.line(spoken(line))])
    }

    @Test func aLineWaitsForItsSpeaker() {
        var captions = LiveCaptions()
        captions.expectVoice(of: line.id)
        #expect(captions.add(line).isEmpty)
        #expect(captions.add(speaker, of: line.id) == [.line(spoken(line))])
        #expect(captions.stopWaiting(for: line.id).isEmpty)
    }

    @Test func aSpeakerThatComesTooLateFollowsTheLine() {
        var captions = LiveCaptions()
        captions.expectVoice(of: line.id)
        #expect(captions.add(line).isEmpty)
        #expect(captions.stopWaiting(for: line.id) == [.line(line)])
        #expect(captions.add(speaker, of: line.id) == [.speaker(speaker, line: line.id)])
    }

    @Test func aLineNobodyIsAskedAboutGoesAtOnce() {
        var captions = LiveCaptions()
        #expect(captions.add(line) == [.line(line)])
        // Nor does one stay behind whose voice couldn't be told.
        captions.expectVoice(of: line.id)
        #expect(captions.add(line).isEmpty)
        #expect(captions.add(nil, of: line.id) == [.line(line)])
    }

    @Test func aPieceWithoutWordsIsNoLine() {
        var captions = LiveCaptions()
        captions.expectVoice(of: line.id)
        captions.leaveOut(line.id)
        #expect(captions.add(speaker, of: line.id).isEmpty)
    }

    // MARK: Messages

    @Test func messagesWithoutSpeakersAreStillRead() throws {
        let job = """
        {"id":"\(UUID().uuidString)","language":"ko","modelDirectory":"/m","hotwords":["a"]}
        """
        let read = try EngineCoding.decode(LiveJob.self, from: Data(job.utf8))
        #expect(read.voiceprints.isEmpty)
        #expect(read.expectedPeople.isEmpty)
        #expect(!read.micIsMe)
        #expect(read.hotwords == ["a"])
        let old = """
        {"id":"\(line.id.uuidString)","track":"system","start":1,"end":2,"text":"네"}
        """
        #expect(try EngineCoding.decode(LiveLine.self, from: Data(old.utf8)) == line)
    }

    @Test func speakersSurviveTheTrip() throws {
        let print = Voiceprint(personID: person, embedding: [0.5, 1], embeddingModelID: "m")
        let job = LiveJob(language: "ko", modelDirectory: "/m", voiceprints: [print], expectedPeople: [person], micIsMe: true)
        #expect(try EngineCoding.decode(LiveJob.self, from: EngineCoding.encode(job)) == job)
        for event in [LiveEvent.line(spoken(line)), .speaker(speaker, line: line.id), .person(person, speaker), .person(nil, speaker)] {
            #expect(try EngineCoding.decode(LiveEvent.self, from: EngineCoding.encode(event)) == event)
        }
    }
}
