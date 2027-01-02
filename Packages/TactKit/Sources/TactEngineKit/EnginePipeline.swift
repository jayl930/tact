import Foundation

/// Runs a job against pluggable engines. Lives in the helper process; pure apart from the injected engines.
public struct EnginePipeline: Sendable {
    /// Only meeting jobs need one; voice clips and the model install don't transcribe.
    public var transcriber: (any Transcriber)?
    public var diarizer: any Diarizer
    public var loader: any AudioLoading
    public var encoder: (any EncoderPreparing)?
    public var matchThreshold: Float
    /// Called when speaker finding fails; the meeting is then transcribed as one speaker.
    public var onDiarizerError: @Sendable (any Error) -> Void

    public init(
        transcriber: (any Transcriber)?,
        diarizer: any Diarizer,
        loader: any AudioLoading,
        encoder: (any EncoderPreparing)? = nil,
        matchThreshold: Float = VoiceMatching.defaultThreshold,
        onDiarizerError: @escaping @Sendable (any Error) -> Void = { _ in }
    ) {
        self.transcriber = transcriber
        self.diarizer = diarizer
        self.loader = loader
        self.encoder = encoder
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
        case .prepareEncoder(let job):
            try prepare(job, progress: progress)
        }
    }

    func run(_ job: MeetingJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> MeetingResult {
        guard let transcriber else {
            throw EngineError.permanent("No transcriber available for this job.")
        }
        var outputs: [TrackOutput] = []
        var speakersFailed = false
        var missingTrack: TrackKind?
        let share = 1.0 / Double(max(job.tracks.count, 1))
        for (number, track) in job.tracks.enumerated() {
            let base = Double(number) * share
            progress(EngineProgress(stage: .loading, fraction: base))
            let audio: AudioSamples
            do {
                audio = try loader.load(path: track.path)
            } catch EngineError.unreadableAudio where job.tracks.count > 1 {
                // Half a meeting is better than none: a crash can leave one of the files empty.
                missingTrack = track.kind
                continue
            }
            let output = try await process(
                audio,
                track: track,
                job: job,
                transcriber: transcriber,
                progress: { progress(EngineProgress(stage: $0, fraction: base + share * $1)) }
            )
            speakersFailed = speakersFailed || output.speakersFailed
            outputs.append(output)
        }

        guard !outputs.isEmpty else {
            throw EngineError.unreadableAudio
        }
        try await settleUnclear(in: &outputs, job: job, transcriber: transcriber)
        Self.dropEchoes(in: &outputs)

        let eligible = VoiceMatching.eligible(
            job.voiceprints,
            modelID: diarizer.embeddingModelID,
            expected: job.expectedPeople
        )
        try await listenAgain(to: &outputs)
        let merged = merge(outputs, voiceprints: eligible)
        progress(EngineProgress(stage: .findingSpeakers, fraction: 1))
        var result = MeetingResult(
            segments: merged.segments,
            speakers: merged.speakers,
            modelID: transcriber.modelID,
            embeddingModelID: diarizer.embeddingModelID
        )
        result.speakersFailed = speakersFailed ? true : nil
        result.missingTrack = missingTrack
        return result
    }

    /// One track's transcript, with the speaker turns it was cut at.
    private struct TrackOutput {
        var track: Track
        var utterances: [Utterance]
        /// Both as in `Transcription`.
        var language: String?
        var guess: String?
        var diarization: Diarization
        var loudness: Loudness
        var speakersFailed: Bool
        /// By local speaker, as `Speaker.shortVoice`.
        var shortVoices: [Int: [Float]] = [:]
    }

    /// Finds the speakers of one track, then transcribes it turn by turn. `progress` gets the fraction of
    /// this track alone.
    private func process(
        _ audio: AudioSamples,
        track: Track,
        job: MeetingJob,
        transcriber: any Transcriber,
        progress: @escaping @Sendable (EngineProgress.Stage, Double) -> Void
    ) async throws -> TrackOutput {
        try Task.checkCancellation()
        // Speakers first: their turns become the transcription chunks.
        let diarization: Diarization
        var speakersFailed = false
        do {
            diarization = try await diarizer.diarize(audio, speakers: track.speakers) { progress(.findingSpeakers, 0.15 * $0) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // No speakers is better than no transcript.
            onDiarizerError(error)
            speakersFailed = true
            diarization = Diarization(turns: [], embeddings: [:])
        }
        try Task.checkCancellation()
        let transcription = try await transcriber.transcribe(
            audio,
            language: LanguageChoice(job.language),
            turns: diarization.turns,
            hotwords: job.hotwords
        ) { progress(.transcribing, 0.15 + 0.85 * $0) }
        return TrackOutput(
            track: track,
            utterances: transcription.utterances,
            language: transcription.language,
            guess: transcription.guess,
            diarization: diarization,
            loudness: Loudness(audio),
            speakersFailed: speakersFailed
        )
    }

    /// Someone who only says "네" in a call leaves too little on their track to tell its language. The other
    /// track tells it when that one is clear, or else what was heard here, or else the app's language. Short
    /// Korean is often missed, but not made up: a track that sounds Korean is, whatever the other one is in.
    /// There is next to no speech on such a track, so it is transcribed again.
    private func settleUnclear(in outputs: inout [TrackOutput], job: MeetingJob, transcriber: any Transcriber) async throws {
        guard job.language == SpokenLanguage.auto else {
            return
        }
        let korean = "ko"
        let told = outputs.compactMap(\.language).first { $0 != SpokenLanguage.auto }
            ?? outputs.compactMap(\.guess).first { $0 == korean }
        for index in outputs.indices where outputs[index].language == nil && !outputs[index].utterances.isEmpty {
            let guess = outputs[index].guess
            guard let language = guess == korean ? korean : told ?? guess ?? job.fallbackLanguage else {
                continue
            }
            try Task.checkCancellation()
            outputs[index].utterances = try await transcriber.transcribe(
                try loader.load(path: outputs[index].track.path),
                language: LanguageChoice(job.language, ifUnclear: language),
                turns: outputs[index].diarization.turns,
                hotwords: job.hotwords
            ) { _ in }.utterances
        }
    }

    /// In a hybrid meeting the room microphone also hears the remote side; those lines are already in the
    /// system track.
    private static func dropEchoes(in outputs: inout [TrackOutput]) {
        guard let system = outputs.firstIndex(where: { $0.track.kind == .system }),
              let mic = outputs.firstIndex(where: { $0.track.kind == .mic }) else {
            return
        }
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

    /// A voice of short lines alone gets a second print from all of them in one piece: a word at a time is
    /// too little to tell whose it is. Left out when a track has no other voice it could be. With only short
    /// voices on a track, the one that speaks most is the clear one.
    private func listenAgain(to outputs: inout [TrackOutput]) async throws {
        for index in outputs.indices {
            let output = outputs[index]
            let lines = Dictionary(grouping: output.utterances) { SpeakerAssignment.speaker(for: $0, in: output.diarization.turns) ?? 0 }
            var short = lines.filter { ShortVoice.isShort($0.value) }
            if short.count == lines.count, let clear = Self.mostSpeech(in: lines) {
                short[clear] = nil
            }
            guard !short.isEmpty else {
                continue
            }
            try Task.checkCancellation()
            let audio = try loader.load(path: output.track.path)
            for (speaker, lines) in short {
                let speech = ShortVoice.speech(of: lines, in: audio)
                var voice: [Float] = []
                if speech.duration >= ShortVoice.minimumSeconds {
                    // Without it the voice only stays on its own.
                    voice = (try? await diarizer.embed(speech, spans: [TimeRange(start: 0, end: speech.duration)]))?.first ?? []
                }
                outputs[index].shortVoices[speaker] = voice
            }
        }
    }

    private static func mostSpeech(in lines: [Int: [Utterance]]) -> Int? {
        let seconds = lines.mapValues { $0.reduce(0) { $0 + max(0, $1.end - $1.start) } }
        // In order, so the same recording always gives the same one.
        return seconds.sorted { $0.key < $1.key }.max { $0.value < $1.value }?.key
    }

    /// Puts the tracks on one timeline and gives every (track, local speaker) a global index, matched
    /// against the known voices.
    private func merge(_ outputs: [TrackOutput], voiceprints: [Voiceprint]) -> (segments: [Segment], speakers: [Speaker]) {
        var matches: [Int: UUID] = [:]
        var segments: [Segment] = []
        var embeddings: [Int: [Float]] = [:]
        var shortVoices: [Int: [Float]] = [:]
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
                shortVoices[new] = output.shortVoices[local]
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
                    track: output.track.kind,
                    quality: SpeakerAssignment.quality(of: utterance, speaker: local, in: output.diarization.turns),
                    wordStarts: utterance.wordStarts
                ))
            }
            // Track by track: the same person can be heard in the room and through the speakers.
            let voices = embeddings.filter { globalIndex.values.contains($0.key) }
            let found = VoiceMatching.match(speakers: voices, voiceprints: voiceprints, threshold: matchThreshold)
            matches.merge(found) { first, _ in first }
        }
        segments.sort { $0.start < $1.start }
        var speakers = Self.speakers(
            in: segments,
            matches: matches,
            embeddings: embeddings,
            talkTime: talkTime,
            count: nextIndex
        )
        for position in speakers.indices {
            speakers[position].shortVoice = shortVoices[speakers[position].index]
        }
        return (segments, speakers)
    }

    /// Every speaker who says something. Unknown voices are numbered by when they first speak.
    private static func speakers(
        in segments: [Segment],
        matches: [Int: UUID],
        embeddings: [Int: [Float]],
        talkTime: [Int: Double],
        count: Int
    ) -> [Speaker] {
        var unknownNumbers: [Int: Int] = [:]
        for segment in segments where matches[segment.speaker] == nil && unknownNumbers[segment.speaker] == nil {
            unknownNumbers[segment.speaker] = unknownNumbers.count + 1
        }
        return (0..<count).compactMap { index -> Speaker? in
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
    }

    func prepare(_ job: EncoderJob, progress: @escaping @Sendable (EngineProgress) -> Void) throws -> EngineResult {
        guard let encoder else {
            throw EngineError.failed("Encoder setup isn't available on this Mac.")
        }
        try encoder.prepare(directory: job.directory) { fraction in
            progress(EngineProgress(stage: .loading, fraction: fraction))
        }
        return .installed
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
        let diarization = try await diarizer.diarize(audio, speakers: nil) { fraction in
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
            throw EngineError.noSpeech
        }
        progress(EngineProgress(stage: .findingSpeakers, fraction: 0.3))
        let embeddings = try await diarizer.embed(audio, spans: parts)
        guard let mean = VoiceMatching.weightedMean(embeddings, weights: parts.map(\.duration)) else {
            throw EngineError.unclearVoice
        }
        progress(EngineProgress(stage: .findingSpeakers, fraction: 1))
        return VoiceEmbedding(
            embedding: mean,
            embeddingModelID: diarizer.embeddingModelID,
            seconds: parts.reduce(0) { $0 + $1.duration }
        )
    }
}
