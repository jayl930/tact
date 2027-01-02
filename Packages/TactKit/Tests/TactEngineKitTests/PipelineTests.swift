import Foundation
import Testing
@testable import TactEngineKit

struct FakeLoader: AudioLoading {
    var seconds: Double
    func load(path: String) throws -> AudioSamples {
        AudioSamples(samples: [Float](repeating: 0, count: Int(seconds * AudioSamples.sampleRate)))
    }
}

struct FakeTranscriber: Transcriber {
    let modelID = "fake"
    var lines: [Utterance]
    var seenTurns: Box<[SpeakerTurn]>?
    var seenHotwords: Box<[String]>?
    func transcribe(
        _ audio: AudioSamples,
        language: LanguageChoice,
        turns: [SpeakerTurn],
        hotwords: [String],
        progress: @Sendable (Double) -> Void
    ) async throws -> Transcription {
        seenTurns?.set(turns)
        seenHotwords?.set(hotwords)
        return Transcription(utterances: lines, language: language.code)
    }
}

final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    func set(_ value: Value) { lock.withLock { stored = value } }
    var value: Value? { lock.withLock { stored } }
}

struct FailingDiarizer: Diarizer {
    let embeddingModelID = "fail"
    func diarize(_ audio: AudioSamples, speakers: SpeakerBounds?,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> Diarization {
        throw EngineError.failed("no models")
    }
    func embed(_ audio: AudioSamples, spans: [TimeRange]) async throws -> [[Float]] {
        throw EngineError.failed("no models")
    }
}

/// One track's file is empty, as after a crash.
private struct HalfLoader: AudioLoading {
    func load(path: String) throws -> AudioSamples {
        guard path != "empty" else {
            throw EngineError.unreadableAudio
        }
        return AudioSamples(samples: [Float](repeating: 0, count: 64_000))
    }
}

@Suite struct UnreadableTrackTests {
    func run(_ paths: [String]) async throws -> MeetingResult {
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: "a")]),
            diarizer: FailingDiarizer(),
            loader: HalfLoader()
        )
        let kinds: [TrackKind] = [.mic, .system]
        let tracks: [Track] = zip(kinds, paths).map { Track(kind: $0, path: $1) }
        return try await pipeline.run(MeetingJob(tracks: tracks, language: "ko", modelID: "m", modelDirectory: "/tmp")) { _ in }
    }

    @Test func theOtherTrackIsStillTranscribed() async throws {
        #expect(try await run(["mic", "empty"]).segments.map(\.track) == [.mic])
    }

    @Test func saysWhenTheSpeakersCouldNotBeToldApart() async throws {
        #expect(try await run(["mic", "system"]).speakersFailed == true)
    }

    @Test func nothingReadableFails() async {
        await #expect(throws: EngineError.unreadableAudio) { try await run(["empty", "empty"]) }
    }
}

/// One voice, the same on every track.
private struct OneVoice: Diarizer {
    let embeddingModelID = "m"
    func diarize(_ audio: AudioSamples, speakers: SpeakerBounds?,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> Diarization {
        Diarization(turns: [SpeakerTurn(start: 0, end: 4, speaker: 0)], embeddings: [0: [1, 0]])
    }
    func embed(_ audio: AudioSamples, spans: [TimeRange]) async throws -> [[Float]] { [] }
}

@Suite struct SamePersonOnBothTracksTests {
    @Test func isNamedOnBoth() async throws {
        let person = UUID()
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: ".")]),
            diarizer: OneVoice(),
            loader: FakeLoader(seconds: 4)
        )
        // No letters, so the echo filter keeps the mic's line.
        let result = try await pipeline.run(MeetingJob(
            tracks: [Track(kind: .mic, path: "mic"), Track(kind: .system, path: "system")],
            language: "ko", modelID: "m", modelDirectory: "/tmp",
            voiceprints: [Voiceprint(personID: person, embedding: [1, 0], embeddingModelID: "m")]
        )) { _ in }
        #expect(result.speakers.count == 2)
        #expect(result.speakers.allSatisfy { $0.personID == person })
        #expect(result.speakersFailed == nil)
    }
}

@Suite struct DiarizeFirstTests {
    @Test func transcriberGetsTheSpeakerTurns() async throws {
        let box = Box<[SpeakerTurn]>()
        let turns = [SpeakerTurn(start: 0, end: 2, speaker: 0), SpeakerTurn(start: 2, end: 4, speaker: 1)]
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: "a")], seenTurns: box),
            diarizer: FakeDiarizer(result: Diarization(turns: turns, embeddings: [0: [1], 1: [2]])),
            loader: FakeLoader(seconds: 4)
        )
        _ = try await pipeline.run(.transcribeMeeting(MeetingJob(
            id: UUID(), tracks: [Track(kind: .mic, path: "x")], language: "ko",
            modelID: "m", modelDirectory: "/tmp"
        ))) { _ in }
        #expect(box.value == turns)
    }

    @Test func transcriberGetsTheHotwords() async throws {
        let box = Box<[String]>()
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [], seenHotwords: box),
            diarizer: FailingDiarizer(),
            loader: FakeLoader(seconds: 4)
        )
        _ = try await pipeline.run(.transcribeMeeting(MeetingJob(
            id: UUID(), tracks: [Track(kind: .mic, path: "x")], language: "ko",
            modelID: "m", modelDirectory: "/tmp", hotwords: ["김민수"]
        ))) { _ in }
        #expect(box.value == ["김민수"])
    }

    @Test func failedDiarizerStillTranscribes() async throws {
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: "a")]),
            diarizer: FailingDiarizer(),
            loader: FakeLoader(seconds: 4)
        )
        let result = try await pipeline.run(.transcribeMeeting(MeetingJob(
            id: UUID(), tracks: [Track(kind: .mic, path: "x")], language: "ko",
            modelID: "m", modelDirectory: "/tmp"
        ))) { _ in }
        guard case .meeting(let meeting) = result else {
            Issue.record("not a meeting")
            return
        }
        #expect(meeting.segments.map(\.text) == ["a"])
        #expect(meeting.speakers.count == 1)
    }
}

@Suite struct TurnChunkingTests {
    @Test func changePointsSitBetweenSpeakers() {
        let turns = [
            SpeakerTurn(start: 0, end: 3, speaker: 0),
            SpeakerTurn(start: 3.2, end: 4, speaker: 0),
            SpeakerTurn(start: 5, end: 8, speaker: 1),
            SpeakerTurn(start: 7, end: 9, speaker: 0),
        ]
        #expect(TurnChunking.changePoints(turns) == [4.5, 7.5])
    }

    @Test func snapsCutsToTheQuietestMoment() {
        var samples = [Float](repeating: 0.5, count: 16_000 * 4)
        for i in 36_000..<37_000 {
            samples[i] = 0
        }
        let snapped = TurnChunking.snapToQuiet([2.0], samples: samples)
        #expect(abs(snapped[0] - 2.28) < 0.03)
    }

    @Test func splitsSpeechAtChangesButKeepsShortPiecesWhole() {
        let chunks: [ClosedRange<Double>] = [0...10, 12...14]
        let split = TurnChunking.split(chunks, at: [4, 9.5, 13])
        #expect(split == [0...4, 4...10, 12...14])
    }
}

struct FakeDiarizer: Diarizer {
    let embeddingModelID = "fake-emb"
    var result: Diarization
    /// What `embed` returns for a span starting at each second; [1, 0] otherwise.
    var spanEmbeddings: [Double: [Float]] = [:]
    func diarize(_ audio: AudioSamples, speakers: SpeakerBounds?,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> Diarization {
        result
    }
    func embed(_ audio: AudioSamples, spans: [TimeRange]) async throws -> [[Float]] {
        spans.map { spanEmbeddings[$0.start] ?? [1, 0] }
    }
}

@Suite struct SpeakerAssignmentTests {
    @Test func picksLargestOverlap() {
        let turns = [SpeakerTurn(start: 0, end: 3, speaker: 0), SpeakerTurn(start: 3, end: 10, speaker: 1)]
        #expect(SpeakerAssignment.speaker(for: Utterance(start: 2, end: 6, text: ""), in: turns) == 1)
    }

    @Test func fallsBackToNearestTurn() {
        let turns = [SpeakerTurn(start: 0, end: 1, speaker: 0), SpeakerTurn(start: 8, end: 9, speaker: 1)]
        #expect(SpeakerAssignment.speaker(for: Utterance(start: 6, end: 7, text: ""), in: turns) == 1)
    }
}

@Suite struct VoiceMatchingTests {
    let ana = UUID()
    let ben = UUID()

    @Test func matchesOneToOneBestFirst() {
        let prints = [
            Voiceprint(personID: ana, embedding: [1, 0], embeddingModelID: "m"),
            Voiceprint(personID: ben, embedding: [0, 1], embeddingModelID: "m"),
        ]
        let result = VoiceMatching.match(speakers: [0: [0.9, 0.1], 1: [0.95, 0.05], 2: [0.1, 0.9]], voiceprints: prints)
        #expect(result[1] == ana)
        #expect(result[0] == nil)
        #expect(result[2] == ben)
    }

    @Test func zeroVectorNeverMatches() {
        #expect(VoiceMatching.cosine([0, 0], [1, 0]) == 0)
    }
}

@Suite struct EchoFilterTests {
    @Test func dropsMicLineThatRepeatsRemoteLine() {
        let system = [Utterance(start: 10, end: 12, text: "시안 링크 다시 공유해 주세요")]
        let mic = [
            Utterance(start: 10.4, end: 12.3, text: "시안 링크 다시 공유해주세요"),
            Utterance(start: 13, end: 14, text: "네 올릴게요"),
        ]
        #expect(EchoFilter.dropEchoes(mic: mic, system: system).map(\.text) == ["네 올릴게요"])
    }

    /// "네" after their "네" is an answer; at the same moment it is an echo.
    @Test func keepsShortRepliesThatMatchTheOtherSide() {
        let system = [Utterance(start: 10, end: 10.6, text: "감사합니다."), Utterance(start: 20, end: 20.6, text: "네.")]
        let mic = [
            Utterance(start: 10.9, end: 11.8, text: "네, 감사합니다."),
            Utterance(start: 20.1, end: 20.7, text: "네."),
        ]
        #expect(EchoFilter.dropEchoes(mic: mic, system: system).map(\.text) == ["네, 감사합니다."])
    }

    @Test func dropsPiecesOfALongRemoteLine() {
        let system = [Utterance(start: 0, end: 12, text: "이번 주 배포는 목요일 오전에 하고 문제가 있으면 금요일에 다시 확인하겠습니다")]
        let mic = [
            Utterance(start: 0.1, end: 4, text: "이번 주 배포는 목요일"),
            Utterance(start: 4, end: 8, text: "오전에 하고 문제가 있으면"),
            Utterance(start: 12.5, end: 14, text: "목요일 오전은 제가 휴가입니다"),
        ]
        #expect(EchoFilter.dropEchoes(mic: mic, system: system).map(\.text) == ["목요일 오전은 제가 휴가입니다"])
    }

    /// One mic line can hold an echo and, once the other side is quiet, what the room said next.
    @Test func keepsALineThatGoesOnAfterTheRemoteSideStops() {
        let remote = "이번 주 배포는 목요일 오전에 하고 문제가 있으면 금요일에 다시 확인하겠습니다"
        let system = [Utterance(start: 0, end: 12, text: remote)]
        let mic = [Utterance(start: 0.1, end: 20, text: remote + " 그럼 제가 회의실을 잡아 둘게요")]
        #expect(EchoFilter.dropEchoes(mic: mic, system: system) == mic)
    }

    /// With word times, the other side's words at the start of such a line go and the room's stay.
    @Test func dropsTheOtherSidesWordsAtTheStartOfALine() {
        let system = [Utterance(start: 0, end: 4, text: "문제가 있으면 금요일에 다시 확인하겠습니다", wordStarts: [0, 1, 1.9, 2.7, 3.1])]
        let words = ["금요일에", "다시", "확인하겠습니다", "그럼", "제가", "회의실을", "잡아", "둘게요"]
        let starts = [2.0, 2.8, 3.2, 5.0, 5.4, 5.8, 6.4, 6.8]
        let mic = [Utterance(start: 2, end: 7.5, text: words.joined(separator: " "), wordStarts: starts)]
        let kept = EchoFilter.dropEchoes(mic: mic, system: system)
        #expect(kept == [Utterance(start: 5, end: 7.5, text: "그럼 제가 회의실을 잡아 둘게요", wordStarts: [5, 5.4, 5.8, 6.4, 6.8])])
    }

    /// Someone in the room who talks over the other side with other words keeps every word.
    @Test func keepsOtherWordsSaidOverTheOtherSide() {
        let system = [Utterance(start: 0, end: 4, text: "문제가 있으면 금요일에 다시 확인하겠습니다", wordStarts: [0, 1, 1.9, 2.7, 3.1])]
        let mic = [Utterance(start: 2, end: 7.5, text: "잠깐만요 그건 제가 정리해서 보내 드릴게요", wordStarts: [2, 2.6, 3.1, 5, 5.8, 6.5])]
        #expect(EchoFilter.dropEchoes(mic: mic, system: system) == mic)
    }

    /// The pairs of letters in a few English words are nearly all somewhere in a long sentence.
    @Test func keepsAShortEnglishLineSaidOverALongOne() {
        let remote = "Today, the only insects that cannot fold back their wings are dragonflies and mayflies."
        let starts: [Double] = (0..<14).map { index in 932.17 + Double(index) * 0.31 }
        let system = [Utterance(start: 932.17, end: 936.52, text: remote, wordStarts: starts)]
        let mic: [Utterance] = [
            Utterance(start: 933.01, end: 934.37, text: "Care to see the data.", wordStarts: [933.01, 933.3, 933.4, 933.7, 933.8]),
            Utterance(start: 934.4, end: 935.6, text: "I hear that too.", wordStarts: [934.4, 934.5, 934.8, 935.1]),
        ]
        #expect(EchoFilter.dropEchoes(mic: mic, system: system) == mic)
    }

    /// Heard through the speakers, some of the words come out wrong.
    @Test func dropsAnEnglishEcho() {
        let remote = "Today, the only insects that cannot fold back their wings are dragonflies and mayflies."
        let played: [Double] = (0..<14).map { index in Double(index) * 0.3 }
        let system = [Utterance(start: 0, end: 5, text: remote, wordStarts: played)]
        let words = ["The", "only", "insect", "that", "can", "fold", "back", "the", "wings"]
        let starts: [Double] = words.indices.map { index in 0.6 + Double(index) * 0.3 }
        let timed = Utterance(start: 0.6, end: 3.6, text: words.joined(separator: " "), wordStarts: starts)
        let untimed = Utterance(start: 3.4, end: 5.2, text: "Our dragonflies and mayflies")
        #expect(EchoFilter.dropEchoes(mic: [timed, untimed], system: system).isEmpty)
    }

    /// The speakers' sound comes back 60 ms later, quieter and over room noise. The words may come out
    /// wrong, so only the sound gives the echo away. Someone answering in the room stays.
    @Test func dropsMicLinesThatSoundLikeTheSystemTrack() {
        let remote = speech(seconds: 8, seed: 1), answer = speech(seconds: 8, seed: 2)
        var room = [Float](repeating: 0, count: 16 * 16_000)
        for index in remote.indices {
            room[index + 960] += remote[index] * 0.2
            room[index + 8 * 16_000 - 1] += answer[index] * 0.2
        }
        for index in room.indices {
            room[index] += index.isMultiple(of: 2) ? 0.0005 : -0.0005
        }
        let mic = [
            Utterance(start: 0.1, end: 7.9, text: "다른 말로 잘못 들린 에코"),
            Utterance(start: 3, end: 3.4, text: "네."),
            Utterance(start: 8, end: 15.9, text: "방에서 한 대답"),
        ]
        let kept = EchoFilter.dropEchoes(
            mic: mic,
            micLoudness: Loudness(AudioSamples(samples: room)),
            systemLoudness: Loudness(AudioSamples(samples: remote + speech(seconds: 8, seed: 3)))
        )
        #expect(kept.map(\.text) == ["방에서 한 대답"])
    }

    /// With noise suppression on, what is left of the echo is far quieter and follows the system track
    /// only loosely. Someone answering in the room is as loud as ever.
    @Test func dropsTheQuietEchoNoiseSuppressionLeaves() {
        let remote = speech(seconds: 8, seed: 1), answer = speech(seconds: 8, seed: 2), other = speech(seconds: 8, seed: 4)
        var room = [Float](repeating: 0, count: 16 * 16_000)
        for index in remote.indices {
            room[index + 960] += remote[index] * 0.01 + other[index] * 0.006
            room[index + 8 * 16_000 - 1] += answer[index] * 0.2
        }
        for index in room.indices {
            room[index] += index.isMultiple(of: 2) ? 0.0005 : -0.0005
        }
        let mic = [
            Utterance(start: 0.1, end: 7.9, text: "다른 말로 잘못 들린 에코"),
            Utterance(start: 8, end: 15.9, text: "방에서 한 대답"),
        ]
        let kept = EchoFilter.dropEchoes(
            mic: mic,
            micLoudness: Loudness(AudioSamples(samples: room)),
            systemLoudness: Loudness(AudioSamples(samples: remote + speech(seconds: 8, seed: 3)))
        )
        #expect(kept.map(\.text) == ["방에서 한 대답"])
    }

    /// A tone that gets louder and quieter at random, as syllables do.
    private func speech(seconds: Int, seed: UInt64) -> [Float] {
        var state = seed
        return (0..<(seconds * 10)).flatMap { _ -> [Float] in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let level = Float(state >> 40) / Float(1 << 24)
            return (0..<1_600).map { sin(Float($0) * 0.3) * level * level * 0.5 }
        }
    }
}

@Suite struct PipelineTests {
    @Test func numbersUnknownSpeakersByFirstAppearanceAndMatchesKnown() async throws {
        let ana = UUID()
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [
                Utterance(start: 0, end: 2, text: "a"),
                Utterance(start: 2, end: 4, text: "b"),
                Utterance(start: 4, end: 6, text: "c"),
            ]),
            diarizer: FakeDiarizer(result: Diarization(
                turns: [
                    SpeakerTurn(start: 0, end: 2, speaker: 5),
                    SpeakerTurn(start: 2, end: 4, speaker: 7),
                    SpeakerTurn(start: 4, end: 6, speaker: 9),
                ],
                embeddings: [5: [0, 1], 7: [1, 0], 9: [0.5, -0.5]]
            )),
            loader: FakeLoader(seconds: 6)
        )
        let job = MeetingJob(
            tracks: [Track(kind: .mic, path: "/x")],
            language: "ko",
            modelID: "fake",
            modelDirectory: "/m",
            voiceprints: [Voiceprint(personID: ana, embedding: [1, 0], embeddingModelID: "fake-emb")]
        )
        let result = try await pipeline.run(job) { _ in }
        #expect(result.speakers.count == 3)
        let bySegment = result.segments.map { result.speakers[$0.speaker] }
        #expect(bySegment[0].unknownNumber == 1)
        #expect(bySegment[1].personID == ana)
        #expect(bySegment[2].unknownNumber == 2)
    }

    /// A line of each length, each by a speaker of its own: the short print every voice got.
    private func shortVoices(of lengths: [Double]) async throws -> [[Float]?] {
        let lines: [Utterance] = lengths.enumerated().map { index, length in
            let start = Double(index) * 10
            return Utterance(start: start, end: start + length, text: "네")
        }
        let turns: [SpeakerTurn] = lines.enumerated().map { SpeakerTurn(start: $1.start, end: $1.end, speaker: $0) }
        var embeddings: [Int: [Float]] = [:]
        for index in lines.indices {
            embeddings[index] = [0, 1]
        }
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: lines),
            diarizer: FakeDiarizer(result: Diarization(turns: turns, embeddings: embeddings)),
            loader: FakeLoader(seconds: 60)
        )
        let job = MeetingJob(tracks: [Track(kind: .mic, path: "/x")], language: "ko", modelID: "fake", modelDirectory: "/m")
        return try await pipeline.run(job) { _ in }.speakers.map(\.shortVoice)
    }

    @Test func amongOnlyShortVoicesTheOneThatSpeaksMostIsClear() async throws {
        let cases: [(lengths: [Double], prints: [[Float]?])] = [
            ([1, 3.5, 3], [[], nil, [1, 0]]),
            ([2, 2], [nil, []]),
            ([1], [nil]),
            ([1, 12], [[], nil]),
        ]
        for (lengths, prints) in cases {
            let made = try await shortVoices(of: lengths)
            #expect(made == prints)
        }
    }

    @Test func aJobWithoutBoundsIsRead() throws {
        let job = EngineJob.transcribeMeeting(MeetingJob(tracks: [Track(kind: .mic, path: "/x")], language: "ko", modelID: "m", modelDirectory: "/m"))
        let data = try JSONEncoder().encode(job)
        #expect(String(bytes: data, encoding: .utf8)?.contains("speakers") == false)
        #expect(try JSONDecoder().decode(EngineJob.self, from: data) == job)
    }

    @Test func voiceprintsFromAnotherEmbeddingModelAreIgnored() async throws {
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: "a")]),
            diarizer: FakeDiarizer(result: Diarization(turns: [SpeakerTurn(start: 0, end: 2, speaker: 0)], embeddings: [0: [1, 0]])),
            loader: FakeLoader(seconds: 2)
        )
        let job = MeetingJob(
            tracks: [Track(kind: .mic, path: "/x")],
            language: "en",
            modelID: "fake",
            modelDirectory: "/m",
            voiceprints: [Voiceprint(personID: UUID(), embedding: [1, 0], embeddingModelID: "old-model")]
        )
        let result = try await pipeline.run(job) { _ in }
        #expect(result.speakers.first?.personID == nil)
    }
}

@Suite struct VoicePartsTests {
    @Test func keptPartsAreAveragedByLength() async throws {
        let pipeline = EnginePipeline(
            transcriber: nil,
            diarizer: FakeDiarizer(result: Diarization(turns: [], embeddings: [:]), spanEmbeddings: [0: [2, 0], 10: [0, 5]]),
            loader: FakeLoader(seconds: 30)
        )
        let job = PartsJob(path: "/x", parts: [TimeRange(start: 0, end: 9), TimeRange(start: 10, end: 13), TimeRange(start: 40, end: 50)])
        guard case .voice(let voice) = try await pipeline.run(.embedParts(job), progress: { _ in }) else {
            Issue.record("expected a voice")
            return
        }
        // The part past the end of the audio is dropped; the others weigh 9 s and 3 s, each made unit length.
        #expect(voice.seconds == 12)
        #expect(voice.embedding == [0.75, 0.25])
        #expect(voice.embeddingModelID == "fake-emb")
    }

    @Test func linesKeepTheirTurnQuality() async throws {
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: "a"), Utterance(start: 2, end: 4, text: "b")]),
            diarizer: FakeDiarizer(result: Diarization(
                turns: [SpeakerTurn(start: 0, end: 2, speaker: 0, quality: 0.9), SpeakerTurn(start: 2, end: 4, speaker: 1, quality: 0.2)],
                embeddings: [0: [1, 0], 1: [0, 1]]
            )),
            loader: FakeLoader(seconds: 4)
        )
        let job = MeetingJob(tracks: [Track(kind: .mic, path: "/x")], language: "en", modelID: "fake", modelDirectory: "/m")
        let result = try await pipeline.run(job) { _ in }
        #expect(result.segments.map(\.quality) == [0.9, 0.2])
    }
}

@Suite struct TooLittleSpeechTests {
    private func learn(_ part: TimeRange) async throws -> VoiceEmbedding {
        let pipeline = EnginePipeline(transcriber: nil, diarizer: OneVoice(), loader: FakeLoader(seconds: 4))
        return try await pipeline.run(PartsJob(path: "", parts: [part])) { _ in }
    }

    /// The helper replies with words. What they say of a voice is the same error again in the app.
    @Test func tooLittleSpeechArrivesAsItWasThrown() async throws {
        await #expect(throws: EngineError.noSpeech) { try await learn(TimeRange(start: 5, end: 9)) }
        await #expect(throws: EngineError.unclearVoice) { try await learn(TimeRange(start: 0, end: 3)) }
        for error in [EngineError.noSpeech, .unclearVoice, .failed("No models")] {
            #expect(EngineError(reply: error.localizedDescription) == error)
        }
        #expect(EngineError(reply: EngineError.cancelledReply) == .cancelled)
        #expect(EngineError(reply: EngineError.unreadableReply) == .unreadableAudio)
        #expect(EngineError(reply: nil) == .failed("The transcription engine returned no result."))
    }
}
