import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// Who is listed for a whole speaker, and for one segment of theirs.
@Suite struct SpeakerCandidateTests {
    private let kim = Person(name: "Kim", colorIndex: 0), lee = Person(name: "Lee", colorIndex: 1)
    private let park = Person(name: "Park", colorIndex: 2), choi = Person(name: "Choi", colorIndex: 3)

    /// By their last meeting.
    private var people: [Person] { [choi, lee, park, kim] }

    /// Kim, Lee and a voice nobody named.
    private var result: MeetingResult {
        MeetingResult(segments: [], speakers: [
            Speaker(index: 0, personID: kim.id, unknownNumber: nil, embedding: [], talkTime: 30),
            Speaker(index: 1, personID: lee.id, unknownNumber: nil, embedding: [], talkTime: 20),
            Speaker(index: 2, personID: nil, unknownNumber: 1, embedding: [], talkTime: 10)
        ], modelID: "m", embeddingModelID: "e")
    }

    private func candidates(_ speaker: Int, forLines: Bool, people: [Person]? = nil) throws -> SpeakerCandidates {
        let group = try #require(result.group(of: speaker))
        return SpeakerCandidates(for: group, forLines: forLines, in: result, people: people ?? self.people, language: .english)
    }

    @Test func aSpeakerIsNeverSomeoneWhoIsAnotherOneHere() throws {
        #expect(try candidates(0, forLines: false).all.map(\.name) == ["Kim", "Choi", "Park"])
        #expect(try candidates(2, forLines: false).all.map(\.name) == ["Choi", "Park"])
    }

    @Test func aSegmentStartsWithTheOthersHere() throws {
        #expect(try candidates(0, forLines: true).all.map(\.name) == ["Kim", "Lee", "Speaker 1", "Choi", "Park"])
        #expect(try candidates(2, forLines: true).all.map(\.name) == ["Kim", "Lee", "Choi", "Park"])
        #expect(try candidates(0, forLines: true).all[2].id == .speaker(2))
    }

    /// A voice that was split in two is named by typing the name.
    @Test func searchingFindsEveryone() throws {
        #expect(try candidates(2, forLines: false).matching("lee").map(\.id) == [.person(lee.id)])
        #expect(try candidates(0, forLines: false).matching("speaker").isEmpty)
        #expect(try candidates(0, forLines: true).matching("speaker").map(\.id) == [.speaker(2)])
    }

    @Test func nobodyIsLeftWhenEveryoneIsHere() throws {
        #expect(try candidates(2, forLines: false, people: [kim, lee]).all.isEmpty)
    }

    /// Someone who was deleted is a voice without a name.
    @Test func aDeletedPersonIsAVoice() throws {
        #expect(try candidates(0, forLines: true, people: [kim, park]).all.map(\.name) == ["Kim", "Speaker 2", "Speaker 1", "Park"])
    }
}
