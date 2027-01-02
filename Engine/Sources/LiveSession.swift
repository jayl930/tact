import Foundation
import os
import Synchronization
import TactEngineKit
import transcribe2

/// The live text of one recording: finds the speech in what arrives, and transcribes each piece once.
/// Listening and transcribing have a queue each, so audio is taken in at once however long a piece takes.
/// Whose voice a piece is, `LiveVoices` finds out beside that.
/// A dictation (`LiveJob.Purpose.typing`) is the same without the voices, and strict: its lines are kept for
/// `finish`, and what can't be transcribed ends it with an error, so no word goes missing unseen.
/// It counts as a job for `IdleExit` from the start until `end`.
final class LiveSession: @unchecked Sendable {
    let id: String

    /// One track. Only touched on `listening`.
    private struct Ear {
        /// Silero's memory of what this track has said so far.
        var state: OpaquePointer
        var cutter: LivePieceCutter
        var isSpeaking = false
        var outlook = LiveOutlook()
    }

    /// Audio that starts this much away from where the last ended, in seconds, isn't its continuation.
    private static let gap = 0.05
    /// Pieces in a row that couldn't be transcribed. The model is loaded again after each.
    private static let failuresBeforeGivingUp = 3

    private let job: LiveJob
    private let isTyping: Bool
    /// Someone waits for a dictation, so it goes before captions.
    private let turn: EngineTurns.Kind
    private let vadPath: String?
    private let send: @Sendable (LiveEvent) -> Void
    private let listening: DispatchQueue
    private let transcribing: DispatchQueue
    /// Stops the piece under way when the session ends.
    private let ended = CancelFlag()
    private let hasEnded = Mutex(false)
    /// Why it ended by itself.
    private let problem = Mutex<String?>(nil)
    /// Nil for a dictation: there is one person, and their models stay out of memory.
    private let voices: LiveVoices?
    private let backlog: Mutex<LiveBacklog>
    private let logger = Logger(subsystem: "Kryptic.Tact.Engine", category: "Live")
    /// Only touched on `listening`. Its own copy, so it never waits for a transcript's.
    private var vad: OpaquePointer?
    private var ears: [TrackKind: Ear] = [:]
    /// Something was said. Only touched on `listening`.
    private var hasPieces = false
    /// What a dictation said so far. Only touched on `transcribing`, or before there is a piece.
    private var lines: [LiveLine] = []
    /// Only touched on `transcribing`.
    private var failures = 0
    /// Only touched on `transcribing`.
    private var language: LiveLanguage

    init(_ job: LiveJob, vadPath: String?, send: @escaping @Sendable (LiveEvent) -> Void) {
        id = job.id.uuidString
        self.job = job
        self.vadPath = vadPath
        self.send = send
        isTyping = job.purpose == .typing
        turn = isTyping ? .typing : .captions
        // Someone waits for a dictation; captions leave the fast cores to the meeting.
        let qos: DispatchQoS = isTyping ? .userInitiated : .utility
        listening = DispatchQueue(label: "Kryptic.Tact.Engine.live.listening", qos: qos)
        transcribing = DispatchQueue(label: "Kryptic.Tact.Engine.live.transcribing", qos: qos)
        voices = isTyping ? nil : LiveVoices(job, send: send)
        backlog = Mutex(isTyping ? LiveBacklog(limit: .infinity) : LiveBacklog())
        language = LiveLanguage(job.language)
        IdleExit.shared.jobStarted()
        listening.async { self.loadVAD() }
        transcribing.async { self.loadModel() }
    }

    func hear(_ audio: LiveAudio, done: @escaping @Sendable () -> Void) {
        listening.async {
            self.listen(to: audio)
            done()
        }
    }

    func flush(_ track: TrackKind) {
        listening.async { self.finishPiece(track, nextStart: nil) }
    }

    /// Ends a dictation. `done` is called once: with everything said, after the last of it was transcribed, or
    /// with why that isn't possible. Behind all audio that came before, which `listening` may still have to
    /// take in, and behind the pieces of it, which may still wait for the model.
    func finish(_ done: @escaping @Sendable (Result<[LiveLine], EngineError>) -> Void) {
        listening.async {
            TrackKind.allCases.forEach { self.finishPiece($0, nextStart: nil) }
            guard self.hasPieces else {
                // Nothing was said: no reason to wait until the model is loaded.
                self.answer(done)
                return
            }
            self.transcribing.async { self.answer(done) }
        }
    }

    /// The session is over with it, however it went.
    private func answer(_ done: @Sendable (Result<[LiveLine], EngineError>) -> Void) {
        if let problem = problem.withLock({ $0 }) {
            done(.failure(.failed(problem)))
        } else if ended.isSet {
            done(.failure(.cancelled))
        } else {
            done(.success(lines))
        }
        end()
    }

    /// Safe to call more than once. What is being transcribed stops within one step of the model.
    func end() {
        let first = hasEnded.withLock { hasEnded in
            defer { hasEnded = true }
            return !hasEnded
        }
        guard first else {
            return
        }
        ended.set()
        voices?.end()
        listening.async {
            self.ears.values.forEach { t2_silero_state_free($0.state) }
            self.ears = [:]
            if let vad = self.vad {
                t2_silero_free(vad)
            }
            self.vad = nil
        }
        // Behind the last piece: the helper must not quit while the model runs.
        transcribing.async { IdleExit.shared.jobEnded() }
    }

    // MARK: Listening

    private func loadVAD() {
        guard !ended.isSet else {
            return
        }
        vad = vadPath.flatMap { t2_silero_init($0) }
        if vad == nil {
            fail("Could not load the speech detection.")
        }
    }

    private func listen(to audio: LiveAudio) {
        guard !ended.isSet, let vad else {
            return
        }
        if let ear = ears[audio.track], abs(audio.start - ear.cutter.end) > Self.gap {
            finishPiece(audio.track, nextStart: audio.start)
        }
        guard var ear = ears[audio.track] ?? t2_silero_state_init(vad).map({
            Ear(state: $0, cutter: LivePieceCutter(startingAt: audio.start, rules: isTyping ? .typing : .init()))
        }) else {
            leaveOut("Could not start the speech detection.")
            return
        }
        var found: UnsafeMutablePointer<Float>?
        let count = audio.samples.withUnsafeBufferPointer {
            t2_silero_push(ear.state, $0.baseAddress, Int32($0.count), &found)
        }
        defer { t2_vad_free(found) }
        guard count >= 0 else {
            leaveOut("The speech detection failed.")
            return
        }
        let probabilities = Array(UnsafeBufferPointer(start: found, count: Int(count)))
        let pieces = ear.cutter.add(audio.samples, probabilities: probabilities)
        note(&ear, pieces, on: audio.track)
        ears[audio.track] = ear
        pieces.forEach { queue(LiveBacklog.Entry(track: audio.track, piece: $0)) }
    }

    /// Some audio can't be taken in. Captions go on without it.
    private func leaveOut(_ reason: String) {
        if isTyping {
            fail(reason)
        } else {
            logger.error("Live text goes on without some audio: \(reason, privacy: .public)")
        }
    }

    /// What follows is new audio: silence in between, or the recording was paused.
    private func finishPiece(_ track: TrackKind, nextStart: Double?) {
        guard !ended.isSet, var ear = ears[track] else {
            return
        }
        let piece = ear.cutter.finish(nextStart: nextStart)
        t2_silero_state_reset(ear.state)
        note(&ear, piece.map { [$0] } ?? [], on: track)
        ears[track] = ear
        if let piece {
            queue(LiveBacklog.Entry(track: track, piece: piece))
        }
    }

    /// Before the pieces are queued, so a line never comes ahead of the word that it is to come.
    private func note(_ ear: inout Ear, _ pieces: [LivePiece], on track: TrackKind) {
        if ear.cutter.isSpeaking != ear.isSpeaking {
            ear.isSpeaking = ear.cutter.isSpeaking
            send(.speaking(track, ear.isSpeaking))
        }
        // The mic may hear it from the speakers too. A dictation has no other side.
        if track == .system, !isTyping {
            ear.outlook.note(pieces, speakingSince: ear.cutter.speakingSince).forEach(send)
        }
    }

    private func queue(_ entry: LiveBacklog.Entry) {
        hasPieces = true
        // Also for pieces that become no text: they too tell how someone sounds.
        voices?.hear(entry)
        let dropped = backlog.withLock { $0.add(entry) }
        dropped.forEach { leaveOut($0) }
        if !dropped.isEmpty {
            logger.warning("Live text can't keep up: \(dropped.count) pieces left out")
        }
        // One block for each piece, and it always runs: also for a piece that was dropped or whose session has ended,
        // where it finds nothing to do. So a turn that is kept for a piece is never kept for good.
        T2Runtime.shared.expectPiece(turn)
        transcribing.async {
            self.transcribeNext()
            T2Runtime.shared.pieceIsOver(self.turn)
        }
    }

    // MARK: Transcribing

    private func loadModel() {
        guard !ended.isSet else {
            return
        }
        do {
            try T2Runtime.shared.prepareLive(request(AudioSamples(samples: []), language: job.language), as: turn)
            send(.ready)
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func transcribeNext() {
        guard !ended.isSet, let next = backlog.withLock({ $0.next() }) else {
            return
        }
        let seconds = next.piece.duration
        let request = request(
            AudioSamples(samples: next.piece.samples),
            language: language.language(forPieceOf: seconds, on: next.track)
        )
        do {
            let heard = try T2Runtime.shared.transcribeLive(request, as: turn, cancel: ended)
            failures = 0
            guard var said = heard else {
                leaveOut(next)
                return
            }
            if let another = language.secondTry(for: said.text, seconds: seconds),
               let again = try? T2Runtime.shared.transcribeLive(
                   self.request(request.audio, language: another), as: turn, cancel: ended
               ),
               language.takes(secondTry: again.text, seconds: seconds, on: next.track) {
                said = again
            }
            language.add(said.text, seconds: seconds, on: next.track)
            let start = next.piece.start
            let line = LiveLine(
                id: next.id,
                track: next.track,
                start: start + said.start,
                end: start + said.end,
                text: said.text,
                wordStarts: said.wordStarts?.map { start + $0 }
            )
            if isTyping {
                lines.append(line)
            }
            voices?.show(line)
        } catch is CancellationError {
            return
        } catch {
            leaveOut(next)
            logger.error("A piece of live text failed: \(error.localizedDescription, privacy: .public)")
            failures += 1
            // A dictation would have a hole in it.
            if isTyping || failures == Self.failuresBeforeGivingUp {
                fail(error.localizedDescription)
            }
        }
    }

    /// The piece becomes no line, so nothing waits for it.
    private func leaveOut(_ entry: LiveBacklog.Entry) {
        voices?.leaveOut(entry.id)
        if entry.track == .system, !isTyping {
            send(.coming(start: entry.piece.start, end: entry.piece.start))
        }
    }

    private func request(_ audio: AudioSamples, language: String) -> T2Runtime.Request {
        T2Runtime.Request(
            audio: audio,
            language: LanguageChoice(language),
            speakerChanges: [],
            hotwords: job.hotwords,
            modelPath: URL(fileURLWithPath: job.modelDirectory).appendingPathComponent("model.bin").path,
            encoderPath: job.encoderDirectory
        )
    }

    private func fail(_ reason: String) {
        guard !ended.isSet else {
            return
        }
        logger.error("Live text ended: \(reason, privacy: .public)")
        // Before `end`, so a `finish` that finds the session over knows why.
        problem.withLock { $0 = reason }
        send(.failed(reason))
        end()
    }
}
