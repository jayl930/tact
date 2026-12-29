import Foundation
import Testing
@testable import TactEngineKit
@testable import TactCore

/// Voices of one person that were heard as several: shown as one, joined only when who was there tells it.
@Suite struct VoiceJoiningTests {
    private let me = UUID(), other = UUID(), third = UUID()
    private static let mine: [Float] = [1, 0, 0]
    private static let nearMine: [Float] = [0.9, 0.3, 0]
    private static let others: [Float] = [0, 1, 0]
    private static let thirds: [Float] = [0, 0, 1]

    private func speaker(_ index: Int, _ person: UUID? = nil, voice: [Float], talk: Double = 60, short: [Float]? = nil) -> Speaker {
        var speaker = Speaker(index: index, personID: person, unknownNumber: nil, embedding: voice, talkTime: talk)
        speaker.shortVoice = short
        return speaker
    }

    private func result(_ speakers: [Speaker], tracks: [TrackKind]) -> MeetingResult {
        let segments = zip(speakers, tracks).map { speaker, track in
            Segment(start: Double(speaker.index) * 5, end: Double(speaker.index) * 5 + 4, text: "말", speaker: speaker.index, track: track)
        }
        return MeetingResult(segments: segments, speakers: speakers, modelID: "m", embeddingModelID: "e")
    }

    private func print(_ person: UUID, _ voice: [Float]) -> Voiceprint {
        Voiceprint(personID: person, embedding: voice, embeddingModelID: "e")
    }

    /// The user's voice in two on the mic, the other person on the Mac's side.
    private var split: MeetingResult {
        result([speaker(0, me, voice: Self.mine, talk: 600), speaker(1, voice: [0.4, 0.4, 0.4], talk: 20, short: Self.nearMine),
                speaker(2, voice: Self.others, talk: 500)], tracks: [.mic, .mic, .system])
    }

    @Test func voicesOfOnePersonAreOneSpeaker() {
        let shown = result([speaker(0, me, voice: Self.mine, talk: 10), speaker(1, me, voice: Self.nearMine, talk: 30),
                            speaker(2, voice: Self.others, talk: 20)], tracks: [.mic, .mic, .system]).groups
        #expect(shown.count == 2)
        #expect(shown.first?.main.index == 1)
        #expect(shown.first?.talkTime == 40)
    }

    @Test func unnamedVoicesStayApart() {
        #expect(result([speaker(0, voice: Self.mine), speaker(1, voice: Self.mine)], tracks: [.mic, .mic]).groups.count == 2)
    }

    @Test func joinsWhenThereAreMoreVoicesThanPeople() {
        let joined = VoiceJoining.join(split, expected: [me, other], voiceprints: [])
        #expect(joined.speakers[1].joined == 0)
        #expect(joined.speakers[1].personID == me)
        #expect(joined.groups.count == 2)
    }

    @Test func joinsNothingWithoutPeople() {
        #expect(VoiceJoining.join(split, expected: [], voiceprints: []).groups.count == 3)
    }

    /// Five were invited and three voices heard: one of the missing may be the short voice.
    @Test func aMissingPersonNobodyKnowsKeepsItApart() {
        #expect(VoiceJoining.join(split, expected: [me, other, third, UUID()], voiceprints: []).groups.count == 3)
    }

    @Test func missingPeopleWhoSoundDifferentDoNotKeepItApart() {
        let joined = VoiceJoining.join(split, expected: [me, other, third], voiceprints: [
            print(other, Self.others), print(third, Self.thirds),
        ])
        #expect(joined.groups.count == 2)
    }

    @Test func aMissingPersonWhoSoundsLikeItKeepsItApart() {
        let joined = VoiceJoining.join(split, expected: [me, other], voiceprints: [print(other, Self.nearMine)])
        #expect(joined.speakers[1].joined == nil)
    }

    @Test func neverAcrossTracksOrBelowTheThreshold() {
        var across = split
        across.segments[1].track = .system
        #expect(VoiceJoining.join(across, expected: [me, other], voiceprints: []).speakers[1].joined == nil)
        var unlike = split
        unlike.speakers[1].shortVoice = Self.thirds
        #expect(VoiceJoining.join(unlike, expected: [me, other], voiceprints: []).speakers[1].joined == nil)
    }

    @Test func whatTheUserTookApartStaysApart() {
        var apart = split
        apart.speakers[1].named = true
        #expect(VoiceJoining.join(apart, expected: [me, other], voiceprints: []).speakers[1].joined == nil)
    }

    @Test func aCallOfTwoIsOneSpeakerOnEachSide() {
        var call = split
        call.speakers[0].personID = nil
        call.speakers[1].shortVoice = nil
        let joined = VoiceJoining.joinCall(call, me: me, other: other)
        #expect(joined.groups.count == 2)
        #expect(joined.speakers.map(\.personID) == [me, me, other])
    }

    @Test func aCallWithSomeoneElseOnTheMicIsLeftAlone() {
        var call = split
        call.speakers[0].personID = third
        #expect(VoiceJoining.joinCall(call, me: me, other: other).speakers[1].joined == nil)
    }

    /// Transcribed again, the engine names only one of the two voices the user had named.
    @Test func bothVoicesKeepTheirNameInANewTranscript() {
        var old = split
        for position in 0...1 {
            old.speakers[position].personID = me
            old.speakers[position].named = true
        }
        let carried = VoiceMemory.carry(old, into: split, people: [me])
        #expect(carried.speakers.map(\.personID) == [me, me, nil])
    }

    @Test func voicesTakenApartStayApartInANewTranscript() {
        var old = split
        old.speakers[1].named = true
        let carried = VoiceMemory.carry(old, into: split, people: [me])
        #expect(VoiceJoining.join(carried, expected: [me, other], voiceprints: []).speakers[1].joined == nil)
    }

    @Test func numbersHaveNoGaps() {
        var numbered = split
        numbered.speakers[1].joined = 0
        #expect(VoiceJoining.number(numbered).speakers.map(\.unknownNumber) == [nil, nil, 1])
    }
}

@Suite struct ShortVoiceTests {
    @Test func onlyVoicesWithoutClearPartsAreShort() {
        let words = (0..<20).map { Utterance(start: Double($0) * 5, end: Double($0) * 5 + 3.9, text: "네") }
        #expect(ShortVoice.isShort(words))
        #expect(!ShortVoice.isShort([Utterance(start: 0, end: 11, text: "길게")]))
    }

    @Test func putsTheLinesTogetherWithoutTheShortestOnes() {
        let audio = AudioSamples(samples: [Float](repeating: 0, count: 160_000))
        let speech = ShortVoice.speech(of: [Utterance(start: 0, end: 2, text: "a"), Utterance(start: 3, end: 3.5, text: "b"),
                                            Utterance(start: 9, end: 12, text: "c")], in: audio)
        #expect(speech.duration == 3)
    }
}
