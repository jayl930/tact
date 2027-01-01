import Foundation
import TactEngineKit

extension ProcessingQueue {
    /// Live text for the recording under way, with the model and the words its transcript will be made
    /// with, and the voices it will look for. Nil while no model is ready.
    public func liveJob(language: String, attendeeIDs: [Person.ID], mode: MeetingMode) -> LiveJob? {
        guard let context = context() else {
            return nil
        }
        return LiveJob(
            language: language,
            modelDirectory: context.modelDirectory,
            encoderDirectory: context.encoderDirectory,
            hotwords: context.usesHotwords ? hotwords(attendees: attendeeIDs, words: context.words) : [],
            voiceprints: library.voiceprints,
            expectedPeople: library.expectedPeople(among: attendeeIDs),
            micIsMe: mode == .online
        )
    }

    /// Voice typing with the model and the glossary's words that transcripts are made with. Whose voice it is
    /// doesn't matter there, so it looks for none. Nil while no model is ready.
    public func typingJob(language: String) -> LiveJob? {
        guard let context = context() else {
            return nil
        }
        return LiveJob(
            language: language,
            modelDirectory: context.modelDirectory,
            encoderDirectory: context.encoderDirectory,
            hotwords: context.usesHotwords ? hotwords(attendees: [], words: context.words) : [],
            purpose: .typing
        )
    }
}
