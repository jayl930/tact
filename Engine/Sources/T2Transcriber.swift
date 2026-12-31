import Foundation
import os
import Synchronization
import TactEngineKit
import transcribe2

/// Cohere Transcribe 2 through transcribe2kr.cpp (a fork of transcribe2.cpp). The audio is cut at
/// speaker turns when there are any, else Silero VAD picks the speech, so silence is never decoded.
/// The loop guard repairs repetition loops, hotwords (the attendees' names) fix near misses, and
/// words are grouped into sentence-sized utterances that never cross a chunk.
struct T2Transcriber: Transcriber {
    let modelID: String
    let modelPath: String
    /// Runs the encoder on the Neural Engine; the engine goes back to the GPU by itself if that fails.
    let encoderPath: String?
    let vadPath: String?
    /// Lets live text in between, see `MeetingJob.sharesEngine`.
    var sharesEngine = false

    func transcribe(
        _ audio: AudioSamples,
        language: LanguageChoice,
        turns: [SpeakerTurn],
        hotwords: [String],
        progress: @Sendable (Double) -> Void
    ) async throws -> Transcription {
        let flag = CancelFlag()
        let changes = TurnChunking.changePoints(turns)
        return try await withTaskCancellationHandler {
            try T2Runtime.shared.transcribe(
                T2Runtime.Request(
                    audio: audio,
                    language: language,
                    speakerChanges: changes,
                    hotwords: hotwords,
                    modelPath: modelPath,
                    encoderPath: encoderPath,
                    vadPath: vadPath,
                    sharesEngine: sharesEngine
                ),
                cancel: flag,
                progress: progress
            )
        } onCancel: {
            flag.set()
        }
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func set() {
        lock.withLock { cancelled = true }
    }

    var isSet: Bool { lock.withLock { cancelled } }
}

/// One loaded model per helper process (the helper quits when idle, which frees it).
/// The C contexts are not thread safe, so everything that touches the context takes a turn first.
final class T2Runtime: @unchecked Sendable {
    static let shared = T2Runtime()

    private let turns = EngineTurns()
    /// Transcripts under way; one of them may be between two turns.
    private let jobs = Mutex(0)
    /// Guards `vad`, which finds the speech of a whole file without taking a turn.
    private let vadLock = NSLock()
    private var context: OpaquePointer?
    private var contextPath: String?
    private var contextEncoder: String?
    private var vad: OpaquePointer?
    private var vadLoadedPath: String?
    private let logger = Logger(subsystem: "Kryptic.Tact.Engine", category: "Transcriber")

    private final class CallbackBox {
        let progress: (Double) -> Void
        let cancel: CancelFlag
        init(progress: @escaping (Double) -> Void, cancel: CancelFlag) {
            self.progress = progress
            self.cancel = cancel
        }
    }

    struct Request {
        var audio: AudioSamples
        var language: LanguageChoice
        /// Where the diarizer heard the speaker change, in seconds.
        var speakerChanges: [Double]
        var hotwords: [String]
        var modelPath: String
        var encoderPath: String?
        var vadPath: String?
        var sharesEngine = false
    }

    func transcribe(_ request: Request, cancel: CancelFlag, progress: @Sendable (Double) -> Void) throws -> Transcription {
        guard FileManager.default.fileExists(atPath: request.modelPath) else {
            throw EngineError.failed("The transcription model is not installed. Download it in Settings.")
        }
        jobs.withLock { $0 += 1 }
        defer { jobs.withLock { $0 -= 1 } }
        _ = try turns.take(.job) { try loadModel(request.modelPath, encoder: request.encoderPath) }
        if cancel.isSet {
            throw CancellationError()
        }
        guard let chunks = speechChunks(request) else {
            return Transcription(utterances: [], language: nil)
        }
        let start = ContinuousClock.now
        let heard = try LanguagePasses.transcribe(chunks, in: request.language) { pass in
            var output = ChunkOutput()
            var done = 0
            for part in EngineTurns.parts(of: pass.chunks, shared: request.sharesEngine) {
                let share = Double(part.count) / Double(max(pass.chunks.count, 1))
                let base = Double(done) / Double(max(pass.chunks.count, 1))
                let made = try turns.take(.job) {
                    try run(request, chunks: Array(part), language: pass.language, cancel: cancel) {
                        progress(pass.progress(base + share * $0))
                    }
                }
                output = output.merged(with: made)
                done += part.count
            }
            return output
        }
        let seconds = (ContinuousClock.now - start) / .seconds(1)
        let encoder = request.encoderPath == nil ? "GPU" : "Neural Engine"
        logger.notice("Transcribed \(request.audio.duration) s in \(seconds) s, encoder: \(encoder, privacy: .public)")
        let utterances = heard.output.utterances(joiner: Self.joiner(request.language.code))
        return Transcription(utterances: utterances, language: heard.language, guess: heard.guess)
    }

    /// Loads the model for live text, so the first words don't wait for it.
    func prepareLive(_ request: Request) throws {
        try turns.take(.live) {
            let request = liveRequest(request)
            _ = try loadModel(request.modelPath, encoder: request.encoderPath)
        }
    }

    /// One piece of live text: all of it is speech. Nil when no words came out.
    func transcribeLive(_ request: Request, cancel: CancelFlag) throws -> Utterance? {
        let output = try turns.take(.live) {
            try run(
                liveRequest(request),
                chunks: [0...request.audio.duration],
                language: request.language.code,
                cancel: cancel
            ) { _ in }
        }
        let joiner = Self.joiner(request.language.code)
        let lines = output.utterances(joiner: joiner)
        guard let first = lines.first, let last = lines.last else {
            return nil
        }
        return Utterance(
            start: first.start,
            end: last.end,
            text: lines.map(\.text).joined(separator: joiner),
            wordStarts: lines.allSatisfy { $0.wordStarts != nil } ? lines.flatMap { $0.wordStarts ?? [] } : nil
        )
    }

    /// A transcript under way may use another model, picked since the recording began. Live text goes along
    /// with that one: loading each in turn would take longer than the text.
    private func liveRequest(_ request: Request) -> Request {
        guard let contextPath, context != nil, jobs.withLock({ $0 }) > 0 else {
            return request
        }
        var request = request
        request.modelPath = contextPath
        request.encoderPath = contextEncoder
        return request
    }

    private static func code(_ language: String) -> String {
        String(language.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }

    private static func joiner(_ language: String) -> String {
        ["ja", "zh"].contains(code(language)) ? "" : " "
    }

    /// Runs the model over some chunks, inside a turn. The engine gives up on the Neural Engine for good after
    /// two failures or slow runs, and a model file without an encoder can't go on without it, so a context
    /// that failed is freed and the work is tried once more with a fresh one. Without that, one slow moment
    /// failed the meeting and every one after it, until the helper quit.
    private func run(
        _ request: Request,
        chunks: [ClosedRange<Double>],
        language: String,
        cancel: CancelFlag,
        progress: (Double) -> Void
    ) throws -> ChunkOutput {
        var triesLeft = 2
        while true {
            let ctx = try loadModel(request.modelPath, encoder: request.encoderPath)
            if cancel.isSet {
                throw CancellationError()
            }
            let status = withoutActuallyEscaping(progress) { progress in
                let callbacks = CallbackBox(progress: progress, cancel: cancel)
                // The C side holds the box unretained until t2_full returns.
                return withExtendedLifetime(callbacks) {
                    decode(ctx, request, language: Self.code(language), chunks: chunks, callbacks: callbacks)
                }
            }
            if status == T2_ERR_ABORTED || cancel.isSet {
                throw CancellationError()
            }
            if status == 0 {
                return output(ctx)
            }
            freeModel()
            triesLeft -= 1
            guard triesLeft > 0 else {
                throw EngineError.failed("Transcription failed (\(status)).")
            }
            logger.warning("Transcription failed (\(status)); loading the model again")
        }
    }

    /// Speech chunks from Silero, cut where the speaker changes; nil when there is no speech at all.
    /// Speech the diarizer missed is still transcribed.
    private func speechChunks(_ request: Request) -> [ClosedRange<Double>]? {
        let samples = request.audio.samples
        var chunks: [ClosedRange<Double>] = [0...request.audio.duration]
        vadLock.lock()
        defer { vadLock.unlock() }
        if let vad = loadVAD(request.vadPath) {
            var found: UnsafeMutablePointer<Double>?
            let count = samples.withUnsafeBufferPointer {
                t2_silero_chunks(vad, $0.baseAddress, Int32($0.count), t2_vad_default_params(), &found)
            }
            defer { t2_vad_free(found) }
            if count == 0 {
                return nil
            }
            if count < 0 {
                logger.error("Silero VAD failed; transcribing all audio")
            } else if let found {
                chunks = (0..<Int(count)).map { found[2 * $0]...found[2 * $0 + 1] }
            }
        }
        return TurnChunking.split(chunks, at: TurnChunking.snapToQuiet(request.speakerChanges, samples: samples))
    }

    /// Runs the model over the chunks and returns transcribe2's status code.
    private func decode(
        _ ctx: OpaquePointer,
        _ request: Request,
        language: String,
        chunks: [ClosedRange<Double>],
        callbacks: CallbackBox
    ) -> Int32 {
        let user = Unmanaged.passUnretained(callbacks).toOpaque()
        let bounds = chunks.flatMap { [$0.lowerBound, $0.upperBound] }
        // C strings for the hotwords, alive until t2_full returns.
        let words = request.hotwords.map { strdup($0) }
        defer { words.forEach { free($0) } }
        let wordPointers: [UnsafePointer<CChar>?] = words.map { $0.map { UnsafePointer($0) } }
        return language.withCString { lang in
            var params = t2_full_default_params()
            params.language = lang
            params.timestamps = T2_TIMESTAMPS_BOUNDARY
            params.loop_guard = true
            params.max_tokens_per_s = 8
            params.n_chunk_bounds = Int32(chunks.count)
            params.progress_callback = { _, percent, user in
                guard let user else {
                    return
                }
                Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().progress(Double(percent) / 100)
            }
            params.progress_user_data = user
            // Polled before every encoder run and decoder step, so cancel stops within one step.
            params.abort_callback = { user in
                guard let user else {
                    return false
                }
                return Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().cancel.isSet
            }
            params.abort_user_data = user
            return bounds.withUnsafeBufferPointer { chunkBounds in
                params.chunk_bounds = chunkBounds.baseAddress
                return wordPointers.withUnsafeBufferPointer { hot in
                    params.hotwords = hot.isEmpty ? nil : hot.baseAddress
                    params.n_hotwords = Int32(hot.count)
                    return request.audio.samples.withUnsafeBufferPointer {
                        t2_full(ctx, params, $0.baseAddress, Int32($0.count))
                    }
                }
            }
        }
    }

    /// Frees the model. Call before the process exits: ggml's Metal backend aborts at exit while a
    /// context is still alive.
    func unload() {
        turns.take(.job) { freeModel() }
        vadLock.withLock {
            if let vad {
                t2_silero_free(vad)
            }
            vad = nil
            vadLoadedPath = nil
        }
    }

    private func freeModel() {
        if let context {
            t2_free(context)
        }
        context = nil
        contextPath = nil
        contextEncoder = nil
    }

    private func loadModel(_ path: String, encoder: String?) throws -> OpaquePointer {
        if let context, contextPath == path, contextEncoder == encoder {
            return context
        }
        freeModel()
        var params = t2_context_default_params()
        // The encoder's parts are loaded for each run and not kept. That saves about 2 GB while live captions
        // run, for about 0.2 s per piece.
        params.coreml_rolling = true
        let loaded = if let encoder {
            // Read while loading only.
            encoder.withCString { directory in
                params.coreml_encoder = directory
                return t2_init_from_file(path, params)
            }
        } else {
            t2_init_from_file(path, params)
        }
        guard let ctx = loaded else {
            throw EngineError.failed("Could not load the transcription model.")
        }
        context = ctx
        contextPath = path
        contextEncoder = encoder
        return ctx
    }

    private func loadVAD(_ path: String?) -> OpaquePointer? {
        guard let path else {
            return nil
        }
        if let vad, vadLoadedPath == path {
            return vad
        }
        guard let loaded = t2_silero_init(path) else {
            logger.error("Could not load Silero VAD at \(path, privacy: .public)")
            return nil
        }
        vad = loaded
        vadLoadedPath = path
        return loaded
    }

    /// Copied out in the turn of its run: the next one replaces it.
    private func output(_ ctx: OpaquePointer) -> ChunkOutput {
        ChunkOutput(
            words: (0..<t2_full_n_words(ctx)).map { index in
                TimedWord(
                    text: String(cString: t2_full_get_word_text(ctx, index)),
                    start: t2_full_get_word_t0(ctx, index),
                    end: t2_full_get_word_t1(ctx, index),
                    chunk: Int(t2_full_get_word_segment(ctx, index))
                )
            },
            segments: (0..<t2_full_n_segments(ctx)).map { index in
                Utterance(
                    start: t2_full_get_segment_t0(ctx, index),
                    end: t2_full_get_segment_t1(ctx, index),
                    text: String(cString: t2_full_get_segment_text(ctx, index)).trimmingCharacters(in: .whitespaces)
                )
            }
        )
    }
}
