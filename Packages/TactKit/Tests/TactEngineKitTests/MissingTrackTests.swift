import Foundation
import Testing
@testable import TactEngineKit

/// One track's file can't be read, as after a crash.
private struct HalfLoader: AudioLoading {
    func load(path: String) throws -> AudioSamples {
        guard path != "empty" else {
            throw EngineError.unreadableAudio
        }
        return AudioSamples(samples: [Float](repeating: 0, count: 64_000))
    }
}

@Suite struct MissingTrackTests {
    @Test(arguments: [.mic, .system, nil] as [TrackKind?])
    func theTranscriptSaysWhichSideItLacks(missing: TrackKind?) async throws {
        let pipeline = EnginePipeline(
            transcriber: FakeTranscriber(lines: [Utterance(start: 0, end: 2, text: "a")]),
            diarizer: FailingDiarizer(),
            loader: HalfLoader()
        )
        let tracks = [TrackKind.mic, .system].map { Track(kind: $0, path: $0 == missing ? "empty" : "audio") }
        let result = try await pipeline.run(MeetingJob(tracks: tracks, language: "ko", modelID: "m", modelDirectory: "/tmp")) { _ in }
        #expect(result.missingTrack == missing)
    }

    /// The transcripts there are don't have it, and the engine's answer crosses as JSON.
    @Test func itIsReadWithAndWithoutIt() throws {
        let old = Data(#"{"segments":[],"speakers":[],"modelID":"m","embeddingModelID":"e"}"#.utf8)
        var result = try JSONDecoder().decode(MeetingResult.self, from: old)
        #expect(result.missingTrack == nil)
        result.missingTrack = .system
        #expect(try JSONDecoder().decode(MeetingResult.self, from: JSONEncoder().encode(result)) == result)
    }
}
