@preconcurrency import CoreML
import FluidAudio
import Foundation
import os
import Synchronization
import TactEngineKit

/// Whose voice each piece of a live session is, found beside its text. A line waits a moment for its speaker,
/// and goes ahead of it when that takes longer. Nothing that goes wrong here ends the session: its lines then
/// come without speakers.
/// It counts as a job for `IdleExit` until its models are done, which can be after the session's end.
final class LiveVoices: Sendable {
    private struct State {
        var captions = LiveCaptions()
        var isOn = true
        /// Seconds of audio not embedded yet.
        var waiting = 0.0
    }

    /// How long a line waits for its speaker, in seconds.
    private static let patience = 0.3
    /// Pieces past this many seconds of waiting audio go without theirs, and so get the speaker before: a
    /// model that is stuck must not collect the whole meeting in memory.
    private static let mostWaiting = 60.0
    /// Pieces in a row that couldn't be embedded.
    private static let failuresBeforeGivingUp = 3

    private let job: LiveJob
    private let send: @Sendable (LiveEvent) -> Void
    private let ended = CancelFlag()
    /// Events are sent inside the lock, so they arrive in the order they were made.
    private let state = Mutex(State())
    private let pieces: AsyncStream<LiveBacklog.Entry>.Continuation
    private let deadlines = DispatchQueue(label: "Kryptic.Tact.Engine.live.deadlines", qos: .utility)
    private let logger = Logger(subsystem: "Kryptic.Tact.Engine", category: "LiveVoices")

    init(_ job: LiveJob, send: @escaping @Sendable (LiveEvent) -> Void) {
        self.job = job
        self.send = send
        let (stream, continuation) = AsyncStream.makeStream(of: LiveBacklog.Entry.self)
        pieces = continuation
        IdleExit.shared.jobStarted()
        Task.detached(priority: .utility) {
            await self.tellApart(stream)
            IdleExit.shared.jobEnded()
        }
    }

    /// Takes in a piece as it is cut, before its text can be ready.
    func hear(_ entry: LiveBacklog.Entry) {
        guard !(job.micIsMe && entry.track == .mic) else {
            return
        }
        state.withLock { state in
            guard state.isOn else {
                return
            }
            state.captions.expectVoice(of: entry.id)
            var entry = entry
            if state.waiting > 0, state.waiting + entry.piece.duration > Self.mostWaiting {
                entry.piece.samples = []
            }
            state.waiting += entry.piece.duration
            pieces.yield(entry)
        }
    }

    func show(_ line: LiveLine) {
        // Nothing went out: it waits.
        if tell({ $0.add(line) }).isEmpty {
            deadlines.asyncAfter(deadline: .now() + Self.patience) {
                self.tell { $0.stopWaiting(for: line.id) }
            }
        }
    }

    /// The piece becomes no line.
    func leaveOut(_ id: UUID) {
        state.withLock { $0.captions.leaveOut(id) }
    }

    /// Safe to call more than once. What the model is doing right now is finished first.
    func end() {
        ended.set()
        pieces.finish()
    }

    @discardableResult
    private func tell(_ change: (inout LiveCaptions) -> [LiveEvent]) -> [LiveEvent] {
        state.withLock { state in
            let events = change(&state.captions)
            if !ended.isSet {
                events.forEach(send)
            }
            return events
        }
    }

    // MARK: Telling apart

    /// One piece after another, in the order they were cut, until the session ends.
    private func tellApart(_ entries: AsyncStream<LiveBacklog.Entry>) async {
        guard !ended.isSet else {
            return
        }
        var embedder: LiveEmbedder?
        do {
            embedder = try await LiveEmbedder(models: FluidDiarizer.modelsDirectory)
        } catch {
            giveUp(error)
        }
        let voiceprints = VoiceMatching.eligible(
            job.voiceprints,
            modelID: FluidDiarizer().embeddingModelID,
            expected: job.expectedPeople
        )
        var tracks: [TrackKind: LiveSpeakers] = [:]
        var failures = 0
        for await entry in entries where !ended.isSet {
            state.withLock { $0.waiting -= entry.piece.duration }
            guard let model = embedder else {
                tell { $0.add(nil, of: entry.id) }
                continue
            }
            var embeddings: [[Float]] = []
            do {
                embeddings = try await model.embed(entry.piece)
                failures = 0
            } catch {
                failures += 1
                if failures == Self.failuresBeforeGivingUp {
                    giveUp(error)
                    embedder = nil
                }
            }
            tell(entry, embeddings, &tracks[entry.track, default: LiveSpeakers(voiceprints: voiceprints)])
        }
    }

    private func tell(_ entry: LiveBacklog.Entry, _ embeddings: [[Float]], _ speakers: inout LiveSpeakers) {
        let heard = speakers.add(embeddings, seconds: entry.piece.duration)
        let named = { LiveSpeaker(session: self.job.id, track: entry.track, index: $0) }
        // Before their line: someone known is never a number first, which would then be missing.
        let namings = heard.namings.map { LiveEvent.person($0.person, named($0.speaker)) }
        tell { namings + $0.add(heard.speaker.map(named), of: entry.id) }
    }

    private func giveUp(_ error: any Error) {
        state.withLock { $0.isOn = false }
        logger.error("Live text goes on without speakers: \(error.localizedDescription, privacy: .public)")
    }
}

/// The part of the speaker models that turns a voice into numbers. A copy of its own, so it never waits for
/// a transcript's, and gone with the session. Only used from one task.
private struct LiveEmbedder {
    /// One part at a time: a piece takes a little longer than with all of them at once, in far less memory.
    private let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig(embeddingBatchSize: 1))

    /// Loads the files as they are: `OfflineDiarizerModels.load` would download what is missing.
    /// Finding who spoke when and grouping voices, the other two models, take memory and aren't needed here.
    init(models: URL) async throws {
        let folder = models.appendingPathComponent(Repo.diarizer.folderName, isDirectory: true)
        // As FluidAudio does: the filter bank is fastest on the CPU.
        let filterBank = try await Self.load(ModelNames.OfflineDiarizer.fbankFile, in: folder, on: .cpuOnly)
        // Not the GPU, which takes far more memory for it.
        let embedding = try await Self.load(ModelNames.OfflineDiarizer.embeddingFile, in: folder, on: .cpuAndNeuralEngine)
        // FluidAudio wants all four. `embedSpans` never uses the segmentation and PLDA models, so the filter
        // bank stands in for them; `process` would fail with it.
        manager.initialize(models: OfflineDiarizerModels(
            segmentationModel: filterBank,
            fbankModel: filterBank,
            embeddingModel: embedding,
            pldaRhoModel: filterBank,
            pldaPsi: [],
            compilationDuration: 0
        ))
    }

    func embed(_ piece: LivePiece) async throws -> [[Float]] {
        guard !piece.samples.isEmpty else {
            return []
        }
        return try await manager.embedSpans(
            audioSource: ArrayAudioSampleSource(samples: piece.samples),
            spans: LiveSpeakers.parts(ofPieceLasting: piece.duration).map { $0.start..<$0.end }
        )
    }

    private static func load(_ file: String, in folder: URL, on units: MLComputeUnits) async throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        return try await MLModel.load(contentsOf: folder.appendingPathComponent(file), configuration: configuration)
    }
}
