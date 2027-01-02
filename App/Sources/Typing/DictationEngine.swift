import Foundation
import TactEngineKit

/// The helper that makes the text. It works for one dictation at a time, and what it tells goes to the one it is of.
/// When it goes away in the middle it is started again, and gets all that was said until then.
@MainActor
final class DictationEngine {
    /// Somebody began to talk in a dictation, or nobody does any more. Also told once when that can be told from
    /// then on, and once when it can't be any more: nobody does then.
    var onSpeaking: (Bool, Dictation) -> Void = { _, _ in }

    private let engine: any TypingEngine
    /// Whom it works for.
    private var served: Dictation?
    /// What it does for that one: a new one each time it begins. What is told belongs to one of these.
    private var session = UUID()

    init(_ engine: any TypingEngine) {
        self.engine = engine
    }

    /// Works for this one until `drop`, and no longer for the one before. Nothing changes when it does already.
    func serve(_ dictation: Dictation) {
        guard dictation !== served, let job = dictation.job else {
            return
        }
        served = dictation
        begin(job, for: dictation)
    }

    /// It is over: what was made of it goes too.
    func drop(_ dictation: Dictation) {
        guard dictation === served else {
            return
        }
        served = nil
        engine.cancel()
    }

    /// All of it as text. When the helper went away it is started again once, and waited for anew.
    func everythingSaid(in dictation: Dictation) async throws -> [LiveLine] {
        let session = self.session
        do {
            return try await engine.finish(session)
        } catch EngineError.crashed where dictation === served {
            // `told` may have heard of it first, and started it already.
            guard session != self.session || beginAgain(for: dictation) else {
                throw EngineError.crashed
            }
            return try await engine.finish(self.session)
        }
    }

    private func begin(_ job: LiveJob, for dictation: Dictation) {
        var job = job
        job.id = UUID()
        session = job.id
        dictation.speech.send(to: engine, as: job) { [weak self, session] event in
            // Not a Task: these have to arrive in order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.told(event, of: dictation, in: session) }
            }
        }
        onSpeaking(false, dictation)
    }

    private func told(_ event: TypingEvent, of dictation: Dictation, in session: UUID) {
        guard session == self.session, dictation === served else {
            return
        }
        switch event {
        case .speaking(let isSpeaking):
            onSpeaking(isSpeaking, dictation)
        case .ended(let error):
            if error == .crashed, beginAgain(for: dictation) {
                return
            }
            // `everythingSaid` says why there is no text. Until then a microphone that was forgotten may not stay on
            // only because nobody can tell whether somebody talks.
            onSpeaking(false, dictation)
        }
    }

    /// The helper quits when it is idle, which can be just as the key is pressed. Only once: one that goes away again
    /// has a reason. Returns whether it began.
    private func beginAgain(for dictation: Dictation) -> Bool {
        guard !dictation.wasStartedAgain, let job = dictation.job else {
            return false
        }
        dictation.wasStartedAgain = true
        begin(job, for: dictation)
        return true
    }
}
