import Foundation
import FluidAudio
import os
import TactEngineKit

/// Who spoke when, with FluidAudio's offline pipeline (pyannote segmentation, WeSpeaker embeddings,
/// VBx clustering on Core ML). Turns never overlap, so each piece of audio is transcribed once.
struct FluidDiarizer: TactEngineKit.Diarizer {
    /// Bump when the models or the embedding kind change: old voiceprints then stop matching.
    let embeddingModelID = "fluidaudio-offline-wespeaker-v2"

    /// Where the Core ML models live. The app installs them at first launch (from Hugging Face)
    /// and checks this folder; keep the two in step.
    static var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tact/Speaker Models", isDirectory: true)
    }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await FluidRuntime.shared.install(models: Self.modelsDirectory, progress: progress)
    }

    func diarize(_ audio: AudioSamples, speakers: SpeakerBounds?,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> Diarization {
        guard audio.duration > 0 else {
            return Diarization(turns: [], embeddings: [:])
        }
        let result: DiarizationResult
        do {
            result = try await FluidRuntime.shared.diarize(audio.samples, speakers: speakers, models: Self.modelsDirectory, progress: progress)
        } catch OfflineDiarizationError.noSpeechDetected {
            // Not a failure: there is nobody to tell apart.
            return Diarization(turns: [], embeddings: [:])
        }
        progress(1)

        // Speaker ids ("S1", …) become indexes in order of first appearance.
        var index: [String: Int] = [:]
        var turns: [SpeakerTurn] = []
        for segment in result.segments.sorted(by: { $0.startTimeSeconds < $1.startTimeSeconds }) {
            let speaker = index[segment.speakerId] ?? {
                let next = index.count
                index[segment.speakerId] = next
                return next
            }()
            turns.append(SpeakerTurn(
                start: Double(segment.startTimeSeconds),
                end: Double(segment.endTimeSeconds),
                speaker: speaker,
                quality: segment.qualityScore
            ))
        }
        var embeddings: [Int: [Float]] = [:]
        for (id, speaker) in index {
            embeddings[speaker] = result.speakerDatabase?[id]
                ?? result.segments.first { $0.speakerId == id }?.embedding
                ?? []
        }
        return Diarization(turns: turns, embeddings: embeddings)
    }

    func embed(_ audio: AudioSamples, spans: [TimeRange]) async throws -> [[Float]] {
        try await FluidRuntime.shared.embed(audio.samples, spans: spans.map { $0.start..<$0.end }, models: Self.modelsDirectory)
    }
}

/// Keeps the models loaded between jobs of one helper process. Calls run one after another (a
/// meeting and a voice clip may overlap), so the manager is never used from two tasks at once.
final class FluidRuntime: @unchecked Sendable {
    static let shared = FluidRuntime()

    private let lock = NSLock()
    private var last: Task<Void, Never>?
    private var manager: OfflineDiarizerManager?
    private var loadedModels: OfflineDiarizerModels?

    func diarize(
        _ samples: [Float],
        speakers: SpeakerBounds?,
        models: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DiarizationResult {
        try await serially {
            try await self.manager(for: speakers, models: models).process(audio: samples) { done, total in
                progress(Double(done) / Double(max(total, 1)))
            }
        }
    }

    /// Bounds get a manager of their own over the same models, so they end with the call they are for.
    private func manager(for speakers: SpeakerBounds?, models: URL) async throws -> OfflineDiarizerManager {
        let usual = try await loaded(models, progress: nil)
        guard let speakers, let loadedModels else {
            return usual
        }
        let manager = OfflineDiarizerManager(config: Self.config.withSpeakers(min: speakers.least, max: speakers.most))
        manager.initialize(models: loadedModels)
        return manager
    }

    private static var config: OfflineDiarizerConfig {
        var config = OfflineDiarizerConfig()
        config.exclusiveSegments = true
        return config
    }

    func embed(_ samples: [Float], spans: [Range<TimeInterval>], models: URL) async throws -> [[Float]] {
        try await serially {
            try await self.loaded(models, progress: nil)
                .embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: spans)
        }
    }

    /// Runs `work` after every earlier call has finished.
    private func serially<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task: Task<T, any Error> = lock.withLock {
            let previous = last
            let task = Task {
                _ = await previous?.value
                try Task.checkCancellation()
                return try await work()
            }
            last = Task { _ = try? await task.value }
            return task
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Downloads what is missing and loads the models (Core ML compiles them on first load).
    func install(models: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        // FluidAudio loads in rounds that each count from 0 to 1; only show it going up.
        let highest = OSAllocatedUnfairLock(initialState: 0.0)
        try await serially {
            _ = try await self.loaded(models) { fraction in
                progress(highest.withLock { value in
                    value = max(value, fraction)
                    return value
                })
            }
        }
        progress(1)
    }

    private func loaded(_ models: URL, progress: (@Sendable (Double) -> Void)?) async throws -> OfflineDiarizerManager {
        if let manager {
            return manager
        }
        let manager = OfflineDiarizerManager(config: Self.config)
        let loaded = try await OfflineDiarizerModels.load(from: models) { update in
            progress?(update.fractionCompleted)
        }
        manager.initialize(models: loaded)
        self.manager = manager
        loadedModels = loaded
        return manager
    }
}
