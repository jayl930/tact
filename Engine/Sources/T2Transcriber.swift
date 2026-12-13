import Foundation
import os
import TactEngineKit
import transcribe2

/// Cohere Transcribe 2 through transcribe2kr.cpp (a fork of transcribe2.cpp). The audio is cut at
/// speaker turns when there are any, else Silero VAD picks the speech, so silence is never decoded.
/// The loop guard repairs repetition loops, hotwords (the attendees' names) fix near misses, and
/// words are grouped into sentence-sized utterances that never cross a chunk.
struct T2Transcriber: Transcriber {
    let modelID: String
    let modelPath: String
    let vadPath: String?

    func transcribe(
        _ audio: AudioSamples,
        language: String,
        turns: [SpeakerTurn],
        hotwords: [String],
        progress: @Sendable (Double) -> Void
    ) async throws -> [Utterance] {
        let flag = CancelFlag()
        let changes = TurnChunking.changePoints(turns)
        return try await withTaskCancellationHandler {
            try T2Runtime.shared.transcribe(
                audio,
                language: language,
                speakerChanges: changes,
                hotwords: hotwords,
                modelPath: modelPath,
                vadPath: vadPath,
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
/// The C contexts are not thread safe, so jobs run one at a time.
final class T2Runtime: @unchecked Sendable {
    static let shared = T2Runtime()

    private let lock = NSLock()
    private var context: OpaquePointer?
    private var contextPath: String?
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

    func transcribe(
        _ audio: AudioSamples,
        language: String,
        speakerChanges: [Double],
        hotwords: [String],
        modelPath: String,
        vadPath: String?,
        cancel: CancelFlag,
        progress: @Sendable (Double) -> Void
    ) throws -> [Utterance] {
        try lock.withLock {
            guard FileManager.default.fileExists(atPath: modelPath) else {
                throw EngineError.failed("The transcription model is not installed. Download it in Settings.")
            }
            let ctx = try loadModel(modelPath)
            if cancel.isSet {
                throw CancellationError()
            }
            let samples = audio.samples
            let code = String(language.prefix { $0 != "-" && $0 != "_" }).lowercased()

            // Speech chunks from Silero, cut where the speaker changes; no speech at all means an
            // empty transcript. Speech the diarizer missed is still transcribed.
            var chunks: [ClosedRange<Double>] = [0...audio.duration]
            if let vad = loadVAD(vadPath) {
                var found: UnsafeMutablePointer<Double>?
                let n = samples.withUnsafeBufferPointer {
                    t2_silero_chunks(vad, $0.baseAddress, Int32($0.count), t2_vad_default_params(), &found)
                }
                defer { t2_vad_free(found) }
                if n == 0 {
                    return []
                }
                if n < 0 {
                    logger.error("Silero VAD failed; transcribing all audio")
                } else if let found {
                    chunks = (0..<Int(n)).map { found[2 * $0]...found[2 * $0 + 1] }
                }
            }
            chunks = TurnChunking.split(chunks, at: TurnChunking.snapToQuiet(speakerChanges, samples: samples))
            let bounds = chunks.flatMap { [$0.lowerBound, $0.upperBound] }
            let nBounds = Int32(chunks.count)

            return try withoutActuallyEscaping(progress) { progress in
                let box = CallbackBox(progress: progress, cancel: cancel)
                let user = Unmanaged.passUnretained(box).toOpaque()
                // C strings for the hotwords, alive until t2_full returns.
                let words = hotwords.map { strdup($0) }
                defer { words.forEach { free($0) } }
                let wordPointers: [UnsafePointer<CChar>?] = words.map { $0.map { UnsafePointer($0) } }
                let rc: Int32 = code.withCString { lang in
                    var p = t2_full_default_params()
                    p.language = lang
                    p.timestamps = T2_TIMESTAMPS_BOUNDARY
                    p.loop_guard = true
                    p.max_tokens_per_s = 8
                    p.n_chunk_bounds = nBounds
                    p.progress_callback = { _, percent, user in
                        guard let user else {
                            return
                        }
                        Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().progress(Double(percent) / 100)
                    }
                    p.progress_user_data = user
                    // Polled before every encoder run and decoder step, so cancel stops within one step.
                    p.abort_callback = { user in
                        guard let user else {
                            return false
                        }
                        return Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().cancel.isSet
                    }
                    p.abort_user_data = user
                    return bounds.withUnsafeBufferPointer { chunkBounds in
                        p.chunk_bounds = chunkBounds.baseAddress
                        return wordPointers.withUnsafeBufferPointer { hot in
                            p.hotwords = hot.isEmpty ? nil : hot.baseAddress
                            p.n_hotwords = Int32(hot.count)
                            return samples.withUnsafeBufferPointer {
                                t2_full(ctx, p, $0.baseAddress, Int32($0.count))
                            }
                        }
                    }
                }
                if rc == T2_ERR_ABORTED || cancel.isSet {
                    throw CancellationError()
                }
                guard rc == 0 else {
                    throw EngineError.failed("Transcription failed (\(rc)).")
                }
                return utterances(ctx, joiner: ["ja", "zh"].contains(code) ? "" : " ")
            }
        }
    }

    /// Frees the model. Call before the process exits: ggml's Metal backend aborts at exit while a
    /// context is still alive.
    func unload() {
        lock.withLock {
            if let context {
                t2_free(context)
            }
            if let vad {
                t2_silero_free(vad)
            }
            context = nil
            contextPath = nil
            vad = nil
            vadLoadedPath = nil
        }
    }

    private func loadModel(_ path: String) throws -> OpaquePointer {
        if let context, contextPath == path {
            return context
        }
        if let context {
            t2_free(context)
            self.context = nil
        }
        guard let ctx = t2_init_from_file(path, t2_context_default_params()) else {
            throw EngineError.failed("Could not load the transcription model.")
        }
        context = ctx
        contextPath = path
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

    private func utterances(_ ctx: OpaquePointer, joiner: String) -> [Utterance] {
        let nWords = t2_full_n_words(ctx)
        if nWords > 0 {
            let words = (0..<nWords).map { i in
                TimedWord(
                    text: String(cString: t2_full_get_word_text(ctx, i)),
                    start: t2_full_get_word_t0(ctx, i),
                    end: t2_full_get_word_t1(ctx, i),
                    chunk: Int(t2_full_get_word_segment(ctx, i))
                )
            }
            return WordGrouping.utterances(words, joiner: joiner)
        }
        // No word times: one utterance per chunk.
        return (0..<t2_full_n_segments(ctx)).compactMap { i in
            let text = String(cString: t2_full_get_segment_text(ctx, i)).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                return nil
            }
            return Utterance(start: t2_full_get_segment_t0(ctx, i), end: t2_full_get_segment_t1(ctx, i), text: text)
        }
    }
}
