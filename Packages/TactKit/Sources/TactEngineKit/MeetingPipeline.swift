import Foundation

/// Runs a job against pluggable engines. Lives in the helper process; pure apart from the injected engines.
public struct EnginePipeline: Sendable {
    /// Only meeting jobs need one; voice clips and the model install don't transcribe.
    public var transcriber: (any Transcriber)?
    public var diarizer: any Diarizer
    public var loader: any AudioLoading
    public var matchThreshold: Float
    /// Called when speaker finding fails; the meeting is then transcribed as one speaker.
    public var onDiarizerError: @Sendable (any Error) -> Void

    public init(
        transcriber: (any Transcriber)?,
        diarizer: any Diarizer,
        loader: any AudioLoading,
        matchThreshold: Float = VoiceMatching.defaultThreshold,
        onDiarizerError: @escaping @Sendable (any Error) -> Void = { _ in }
    ) {
        self.transcriber = transcriber
        self.diarizer = diarizer
        self.loader = loader
        self.matchThreshold = matchThreshold
        self.onDiarizerError = onDiarizerError
    }

    public func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        switch job {
        case .transcribeMeeting(let meeting):
            .meeting(try await run(meeting, progress: progress))
        case .diarizeClip(let clip):
            .clip(try await run(clip, progress: progress))
        case .installSpeakerModels:
            try await installSpeakerModels(progress: progress)
        case .embedParts(let parts):
            .voice(try await run(parts, progress: progress))
        }
    }

    func run(_ job: MeetingJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> MeetingResult {
        guard let transcriber else {
            throw EngineError.failed("No transcriber for this job.")
        }
        struct TrackOutput {
            var kind: TrackKind
            var utterances: [Utterance]
            var diarization: Diarization
            var loudness: Loudness
        }

        var outputs: [TrackOutput] = []
        var speakersFailed = false
        let share = 1.0 / Double(max(job.tracks.count, 1))
        for (n, track) in job.tracks.enumerated() {
            let base = Double(n) * share
            progress(EngineProgress(stage: .loading, fraction: base))
            let audio: AudioSamples
            do {
                audio = try loader.load(path: track.path)
            } catch EngineError.unreadableAudio where job.tracks.count > 1 {
                // Half a meeting is better than none: a crash can leave one of the files empty.
                continue
            }
            try Task.checkCancellation()
            // Speakers first: their turns become the transcription chunks.
            let diarization: Diarization
            do {
                diarization = try await diarizer.diarize(audio) { fraction in
                    progress(EngineProgress(stage: .findingSpeakers, fraction: base + share * 0.15 * fraction))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // No speakers is better than no transcript.
                onDiarizerError(error)
                speakersFailed = true
                diarization = Diarization(turns: [], embeddings: [:])
            }
            try Task.checkCancellation()
            let utterances = try await transcriber.transcribe(
                audio,
                language: job.language,
                turns: diarization.turns,
                hotwords: job.hotwords
            ) { fraction in
                progress(EngineProgress(stage: .transcribing, fraction: base + share * (0.15 + 0.85 * fraction)))
            }
            outputs.append(TrackOutput(
                kind: track.kind,
                utterances: utterances,
                diarization: diarization,
                loudness: Loudness(audio)
            ))
        }

        guard !outputs.isEmpty else {
            throw EngineError.unreadableAudio
        }

        if let system = outputs.firstIndex(where: { $0.kind == .system }),
           let mic = outputs.firstIndex(where: { $0.kind == .mic }) {
            outputs[mic].utterances = EchoFilter.dropEchoes(
                mic: outputs[mic].utterances,
                system: outputs[system].utterances
            )
            outputs[mic].utterances = EchoFilter.dropEchoes(
                mic: outputs[mic].utterances,
                micLoudness: outputs[mic].loudness,
                systemLoudness: outputs[system].loudness
            )
        }

        let eligible = job.voiceprints.filter { print in
            print.embeddingModelID == diarizer.embeddingModelID
                && (job.expectedPeople.isEmpty || job.expectedPeople.contains(print.personID))
        }

        // Give every (track, local speaker) a global index.
        var matches: [Int: UUID] = [:]
        var segments: [Segment] = []
        var embeddings: [Int: [Float]] = [:]
        var talkTime: [Int: Double] = [:]
        var nextIndex = 0
        for output in outputs {
            var globalIndex: [Int: Int] = [:]
            func index(for local: Int) -> Int {
                if let existing = globalIndex[local] {
                    return existing
                }
                let new = nextIndex
                nextIndex += 1
                globalIndex[local] = new
                embeddings[new] = output.diarization.embeddings[local] ?? []
                return new
            }
            for utterance in output.utterances {
                let local = SpeakerAssignment.speaker(for: utterance, in: output.diarization.turns) ?? 0
                let speaker = index(for: local)
                talkTime[speaker, default: 0] += max(0, utterance.end - utterance.start)
                segments.append(Segment(
                    start: utterance.start,
                    end: utterance.end,
                    text: utterance.text,
                    speaker: speaker,
                    track: output.kind,
                    quality: SpeakerAssignment.quality(of: utterance, speaker: local, in: output.diarization.turns),
                    wordStarts: utterance.wordStarts
                ))
            }
            // Track by track: the same person can be heard in the room and through the speakers.
            let voices = embeddings.filter { globalIndex.values.contains($0.key) }
            matches.merge(VoiceMatching.match(speakers: voices, voiceprints: eligible, threshold: matchThreshold)) { first, _ in first }
        }
        segments.sort { $0.start < $1.start }

        // Number unknown voices by first appearance.
        var unknownNumbers: [Int: Int] = [:]
        for segment in segments where matches[segment.speaker] == nil && unknownNumbers[segment.speaker] == nil {
            unknownNumbers[segment.speaker] = unknownNumbers.count + 1
        }

        let speakers = (0..<nextIndex).compactMap { index -> Speaker? in
            guard let time = talkTime[index] else {
                return nil
            }
            return Speaker(
                index: index,
                personID: matches[index],
                unknownNumber: unknownNumbers[index],
                embedding: embeddings[index] ?? [],
                talkTime: time
            )
        }
        progress(EngineProgress(stage: .findingSpeakers, fraction: 1))
        var result = MeetingResult(
            segments: segments,
            speakers: speakers,
            modelID: transcriber.modelID,
            embeddingModelID: diarizer.embeddingModelID
        )
        result.speakersFailed = speakersFailed ? true : nil
        return result
    }

    func installSpeakerModels(progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        try await diarizer.install { fraction in
            progress(EngineProgress(stage: .downloading, fraction: fraction))
        }
        return .installed
    }

    func run(_ job: ClipJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> ClipResult {
        progress(EngineProgress(stage: .loading, fraction: 0))
        let audio = try loader.load(path: job.path)
        let diarization = try await diarizer.diarize(audio) { fraction in
            progress(EngineProgress(stage: .findingSpeakers, fraction: fraction))
        }
        let bySpeaker = Dictionary(grouping: diarization.turns, by: \.speaker)
        let speakers = bySpeaker.keys.sorted().map { index in
            ClipSpeaker(
                index: index,
                turns: (bySpeaker[index] ?? []).map { TimeRange(start: $0.start, end: $0.end, quality: $0.quality) },
                embedding: diarization.embeddings[index] ?? []
            )
        }
        .sorted { $0.talkTime > $1.talkTime }
        return ClipResult(speakers: speakers, embeddingModelID: diarizer.embeddingModelID)
    }

    /// Embeds each kept part, then averages them by length.
    func run(_ job: PartsJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> VoiceEmbedding {
        progress(EngineProgress(stage: .loading, fraction: 0))
        let audio = try loader.load(path: job.path)
        let parts = job.parts.filter { $0.duration > 0 && $0.start < audio.duration }
        guard !parts.isEmpty else {
            throw EngineError.failed("No speech in the chosen parts.")
        }
        progress(EngineProgress(stage: .findingSpeakers, fraction: 0.3))
        let embeddings = try await diarizer.embed(audio, spans: parts)
        guard let mean = VoiceMatching.weightedMean(embeddings, weights: parts.map(\.duration)) else {
            throw EngineError.failed("Couldn't learn a voice from these parts.")
        }
        progress(EngineProgress(stage: .findingSpeakers, fraction: 1))
        return VoiceEmbedding(
            embedding: mean,
            embeddingModelID: diarizer.embeddingModelID,
            seconds: parts.reduce(0) { $0 + $1.duration }
        )
    }
}
