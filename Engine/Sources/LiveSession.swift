import Foundation
import os
import Synchronization
import TactEngineKit
import transcribe2

/// The live text of one recording: finds the speech in what arrives, and transcribes each piece once.
/// Listening and transcribing have a queue each, so audio is taken in at once however long a piece takes.
/// Whose voice a piece is, `LiveVoices` finds out beside that.
/// It counts as a job for `IdleExit` from the start until `end`.
final class LiveSession: @unchecked Sendable {
    let id: String

    /// One track. Only touched on `listening`.
    private struct Ear {
        /// Silero's memory of what this track has said so far.
        var state: OpaquePointer
        var cutter: LivePieceCutter
        var isSpeaking = false
    }

    /// Audio that starts this much away from where the last ended, in seconds, isn't its continuation.
    private static let gap = 0.05
    /// Pieces in a row that couldn't be transcribed, each after loading the model again.
    private static let failuresBeforeGivingUp = 3

    private let job: LiveJob
    private let vadPath: String?
    private let send: @Sendable (LiveEvent) -> Void
    private let listening = DispatchQueue(label: "Kryptic.Tact.Engine.live.listening", qos: .utility)
    private let transcribing = DispatchQueue(label: "Kryptic.Tact.Engine.live.transcribing", qos: .utility)
    /// Stops the piece under way when the session ends.
    private let ended = CancelFlag()
    private let hasEnded = Mutex(false)
    private let voices: LiveVoices
    private let backlog = Mutex(LiveBacklog())
    private let logger = Logger(subsystem: "Kryptic.Tact.Engine", category: "Live")
    /// Only touched on `listening`. Its own copy, so it never waits for a transcript's.
    private var vad: OpaquePointer?
    private var ears: [TrackKind: Ear] = [:]
    /// Only touched on `transcribing`.
    private var failures = 0
    /// Only touched on `transcribing`.
    private var language: LiveLanguage

    init(_ job: LiveJob, vadPath: String?, send: @escaping @Sendable (LiveEvent) -> Void) {
        id = job.id.uuidString
        self.job = job
        self.vadPath = vadPath
        self.send = send
        voices = LiveVoices(job, send: send)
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
        voices.end()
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
            Ear(state: $0, cutter: LivePieceCutter(startingAt: audio.start))
        }) else {
            return
        }
        var found: UnsafeMutablePointer<Float>?
        let count = audio.samples.withUnsafeBufferPointer {
            t2_silero_push(ear.state, $0.baseAddress, Int32($0.count), &found)
        }
        defer { t2_vad_free(found) }
        guard count >= 0 else {
            return
        }
        let probabilities = Array(UnsafeBufferPointer(start: found, count: Int(count)))
        let pieces = ear.cutter.add(audio.samples, probabilities: probabilities)
        note(&ear, on: audio.track)
        ears[audio.track] = ear
        pieces.forEach { queue(LiveBacklog.Entry(track: audio.track, piece: $0)) }
    }

    /// What follows is new audio: silence in between, or the recording was paused.
    private func finishPiece(_ track: TrackKind, nextStart: Double?) {
        guard !ended.isSet, var ear = ears[track] else {
            return
        }
        let piece = ear.cutter.finish(nextStart: nextStart)
        t2_silero_state_reset(ear.state)
        note(&ear, on: track)
        ears[track] = ear
        if let piece {
            queue(LiveBacklog.Entry(track: track, piece: piece))
        }
    }

    private func note(_ ear: inout Ear, on track: TrackKind) {
        if ear.cutter.isSpeaking != ear.isSpeaking {
            ear.isSpeaking = ear.cutter.isSpeaking
            send(.speaking(track, ear.isSpeaking))
        }
    }

    private func queue(_ entry: LiveBacklog.Entry) {
        // Also for pieces that become no text: they too tell how someone sounds.
        voices.hear(entry)
        let dropped = backlog.withLock { $0.add(entry) }
        dropped.forEach { voices.leaveOut($0) }
        if !dropped.isEmpty {
            logger.warning("Live text can't keep up: \(dropped.count) pieces left out")
        }
        transcribing.async { self.transcribeNext() }
    }

    // MARK: Transcribing

    private func loadModel() {
        guard !ended.isSet else {
            return
        }
        do {
            try T2Runtime.shared.prepareLive(request(AudioSamples(samples: []), language: job.language))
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
            let heard = try T2Runtime.shared.transcribeLive(request, cancel: ended)
            failures = 0
            guard var said = heard else {
                voices.leaveOut(next.id)
                return
            }
            if let another = language.secondTry(for: said.text, seconds: seconds),
               let again = try? T2Runtime.shared.transcribeLive(self.request(request.audio, language: another), cancel: ended),
               language.takes(secondTry: again.text, seconds: seconds, on: next.track) {
                said = again
            }
            language.add(said.text, seconds: seconds, on: next.track)
            let start = next.piece.start
            voices.show(LiveLine(
                id: next.id,
                track: next.track,
                start: start + said.start,
                end: start + said.end,
                text: said.text,
                wordStarts: said.wordStarts?.map { start + $0 }
            ))
        } catch is CancellationError {
            return
        } catch {
            voices.leaveOut(next.id)
            logger.error("A piece of live text failed: \(error.localizedDescription, privacy: .public)")
            failures += 1
            if failures == Self.failuresBeforeGivingUp {
                fail(error.localizedDescription)
            }
        }
    }

    private func request(_ audio: AudioSamples, language: String) -> T2Runtime.Request {
        T2Runtime.Request(
            audio: audio,
            language: LanguageChoice(language),
            speakerChanges: [],
            hotwords: job.hotwords,
            modelPath: URL(fileURLWithPath: job.modelDirectory).appendingPathComponent("model.bin").path,
            encoderPath: job.encoderDirectory,
            sharesEngine: true
        )
    }

    private func fail(_ reason: String) {
        guard !ended.isSet else {
            return
        }
        logger.error("Live text ended: \(reason, privacy: .public)")
        send(.failed(reason))
        end()
    }
}
