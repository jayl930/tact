import Foundation
import Testing
@testable import TactEngineKit

/// How a failure gets from the helper to the app: as one line of text.
@Suite struct EngineErrorTests {
    @Test(arguments: [EngineError.cancelled, .unreadableAudio, .noSpeech, .unclearVoice, .failed("No models"),
                      .permanent("Unsupported audio format: /a: b.x"), .permanent("")])
    func aFailureArrivesAsItWasThrown(_ error: EngineError) {
        #expect(EngineError(reply: EngineError.reply(to: error)) == error)
    }

    @Test func wordsAloneAreAFailureThatMayPass() {
        #expect(EngineError(reply: "Transcription failed (7).") == .failed("Transcription failed (7)."))
        let other = CocoaError(.fileReadNoSuchFile)
        #expect(EngineError(reply: EngineError.reply(to: other)) == .failed(other.localizedDescription))
    }

    @Test func thePersonReadsTheSameWordsForEitherKind() {
        #expect(EngineError.permanent("No room.").localizedDescription == "No room.")
        #expect(EngineError.failed("No room.").localizedDescription == "No room.")
    }

    @Test(arguments: [EngineError.permanent("x"), .unreadableAudio, .noSpeech, .unclearVoice])
    func whatIsSaidOfTheJobOrItsAudioIsFinal(_ error: EngineError) {
        #expect(error.isFinal)
    }

    @Test(arguments: [EngineError.failed("x"), .crashed, .cancelled])
    func whatMayHaveACauseElsewhereIsNotFinal(_ error: EngineError) {
        #expect(!error.isFinal)
    }

    /// The helper always makes one for a meeting, so a missing one is a mistake in the code.
    @Test func aMeetingWithoutATranscriberFailsForGood() async {
        let pipeline = EnginePipeline(transcriber: nil, diarizer: FakeDiarizer(result: Diarization(turns: [], embeddings: [:])),
                                      loader: FakeLoader(seconds: 1))
        let job = MeetingJob(tracks: [Track(kind: .mic, path: "/x")], language: "en", modelID: "m", modelDirectory: "/m")
        await #expect(throws: EngineError.permanent("No transcriber available for this job.")) {
            try await pipeline.run(job) { _ in }
        }
    }
}
