import AVFoundation
import Foundation
import Observation
import os
import TactCore
import TactEngineKit

/// People › Teach voices, and "Learn voice" in a transcript. Nothing is added to a voice unless the
/// user asks: Teach voices adds only the parts they keep, Learn voice only the clear parts.
@MainActor
@Observable
final class VoiceTeacher {
    enum Phase: Equatable {
        case idle
        case analyzing(Double)
        case ready
        case failed(String)
    }

    /// One voice in the recording being taught from.
    struct Voice: Identifiable, Equatable {
        let id: Int
        /// "Speaker 2", or the transcript's name for them.
        var label: String
        var personID: UUID?
        var parts: [VoicePart]
        /// The audio file the parts are in.
        var audioPath: String
    }

    private(set) var phase: Phase = .idle
    private(set) var title = ""
    private(set) var subtitle = ""
    private(set) var voices: [Voice] = []
    /// The transcript being taught from; nil for an audio file.
    private(set) var recordingID: UUID?
    var selected: Int?
    /// Voice id -> ids of the parts the user keeps.
    var kept: [Int: Set<Int>] = [:]
    /// Voices added in this session.
    private(set) var added: Set<Int> = []
    /// The voice being added right now.
    private(set) var adding: Int?
    private(set) var addError: String?
    /// (voice, part) playing, if any.
    private(set) var playing: PartID?

    struct PartID: Hashable {
        let voice: Int
        let part: Int
    }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let engine: any Engine
    @ObservationIgnored private let clipsDirectory: URL
    /// A copy of an audio file being taught from, removed on reset.
    @ObservationIgnored private var fileCopy: URL?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var playStop: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "VoiceTeacher")

    init(library: Library, engine: any Engine, clipsDirectory: URL) {
        self.library = library
        self.engine = engine
        self.clipsDirectory = clipsDirectory
    }

    // MARK: Sources

    /// Teach from a transcript: its speakers and lines are already there.
    func start(_ recording: Recording) {
        reset()
        guard let result = recording.result else {
            return
        }
        recordingID = recording.id
        title = recording.title
        subtitle = AppLanguage.current.dayAndTime(recording.startedAt) + " · " + Self.summary(recording.duration, voices: result.speakers.count)
        let names = library.names
        let label = { (index: Int) -> String in
            guard let speaker = result.speakers.first(where: { $0.index == index }) else {
                return tr("Speaker", "화자")
            }
            return TranscriptRenderer.label(for: speaker, in: result, names: names, language: .current)
        }
        voices = result.speakers.sorted { $0.talkTime > $1.talkTime }.map { speaker in
            let track = result.segments.first { $0.speaker == speaker.index }?.track ?? .mic
            return Voice(
                id: speaker.index,
                label: label(speaker.index),
                personID: speaker.personID.flatMap { library.person($0) }?.id,
                parts: VoiceParts.parts(of: speaker.index, in: result, label: label),
                audioPath: track == .system ? recording.systemURL.path : recording.micURL.path
            )
        }
        keepClearParts()
        selected = voices.first?.id
        phase = .ready
    }

    /// "18 min · 4 voices"
    private static func summary(_ seconds: Double, voices: Int) -> String {
        AppLanguage.current.length(seconds) + " · " + tr(voices == 1 ? "1 voice" : "\(voices) voices", "목소리 \(voices)개")
    }

    /// Teach from any audio file: Tact splits it by voice first.
    func analyze(_ url: URL) {
        reset()
        title = url.deletingPathExtension().lastPathComponent
        phase = .analyzing(0)
        task = Task {
            do {
                // The helper only reads from Application Support, so copy the file there first.
                let sources = clipsDirectory.appendingPathComponent("Sources", isDirectory: true)
                try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
                let copy = sources.appendingPathComponent("\(UUID().uuidString).\(url.pathExtension)")
                let duration = try await FileCopy.copy(url, to: copy)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: copy)
                    return
                }
                fileCopy = copy
                let result = try await engine.run(.diarizeClip(ClipJob(path: copy.path))) { progress in
                    Task { @MainActor in
                        if case .analyzing = self.phase {
                            self.phase = .analyzing(progress.fraction)
                        }
                    }
                }
                guard case .clip(let clip) = result else {
                    throw EngineError.failed("Unexpected engine result.")
                }
                try Task.checkCancellation()
                subtitle = tr("Audio file", "오디오 파일") + " · " + Self.summary(duration, voices: clip.speakers.count)
                voices = clip.speakers.enumerated().map { position, speaker in
                    Voice(id: speaker.index, label: tr("Speaker \(position + 1)", "화자 \(position + 1)"), personID: nil,
                          parts: VoiceParts.parts(of: speaker), audioPath: copy.path)
                }
                keepClearParts()
                selected = voices.first?.id
                phase = .ready
            } catch {
                // Closed while analyzing: reset already cleared the screen.
                if !Task.isCancelled {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// Parts marked too short, noisy or overlapping start unticked.
    private func keepClearParts() {
        kept = Dictionary(uniqueKeysWithValues: voices.map { voice in
            (voice.id, Set(voice.parts.filter(\.isClear).map(\.id)))
        })
    }

    // MARK: Choosing

    func setPerson(_ person: UUID, for voice: Int) {
        guard let position = voices.firstIndex(where: { $0.id == voice }) else {
            return
        }
        voices[position].personID = person
        voices[position].label = library.person(person)?.name ?? voices[position].label
        added.remove(voice)
    }

    func toggle(_ part: Int, of voice: Int) {
        if kept[voice, default: []].contains(part) {
            kept[voice]?.remove(part)
        } else {
            kept[voice, default: []].insert(part)
        }
    }

    func keptParts(of voice: Voice) -> [VoicePart] {
        let ids = kept[voice.id] ?? []
        return voice.parts.filter { ids.contains($0.id) }
    }

    // MARK: Listening

    /// Plays one part from start to end. Pressing it again, or another part, stops it.
    func togglePlay(_ part: VoicePart, of voice: Voice) {
        let id = PartID(voice: voice.id, part: part.id)
        let wasPlaying = playing == id
        stopPlaying()
        guard !wasPlaying, let player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: voice.audioPath)) else {
            return
        }
        player.currentTime = part.range.start
        player.play()
        self.player = player
        playing = id
        let seconds = part.range.duration
        playStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else {
                return
            }
            self?.stopPlaying()
        }
    }

    func stopPlaying() {
        playStop?.cancel()
        playStop = nil
        player?.stop()
        player = nil
        playing = nil
    }

    // MARK: Adding

    /// Learns from the kept parts and adds them to the person's voice as one sample.
    func add(_ voice: Voice) {
        guard let person = voice.personID, adding == nil else {
            return
        }
        let parts = keptParts(of: voice)
        guard !parts.isEmpty else {
            return
        }
        adding = voice.id
        addError = nil
        stopPlaying()
        Task {
            defer { adding = nil }
            do {
                try await learn(parts, audioPath: voice.audioPath, person: person, source: title, recordingID: recordingID)
                added.insert(voice.id)
            } catch {
                logger.error("Adding a voice failed: \(error.localizedDescription, privacy: .public)")
                addError = error.localizedDescription
            }
        }
    }

    enum LearnOutcome {
        case learned
        /// Too little clear speech to learn from.
        case unclear
    }

    /// "Learn voice" in a transcript: all of the speaker's clear parts, at once.
    func learnAll(from recording: Recording, speaker index: Int, person: UUID) async throws -> LearnOutcome {
        guard let result = recording.result, !recording.audioDeleted else {
            return .unclear
        }
        let names = library.names
        let parts = VoiceParts.parts(of: index, in: result) { other in
            result.speakers.first { $0.index == other }.map { TranscriptRenderer.label(for: $0, in: result, names: names, language: .current) } ?? tr("someone", "다른 사람")
        }
        .filter(\.isClear)
        guard VoiceParts.seconds(parts) >= VoiceParts.minimumToLearn else {
            return .unclear
        }
        let track = result.segments.first { $0.speaker == index }?.track ?? .mic
        let path = track == .system ? recording.systemURL.path : recording.micURL.path
        try await learn(parts, audioPath: path, person: person, source: recording.title, recordingID: recording.id)
        return .learned
    }

    /// Whether "Learn voice" has anything to learn from for this speaker.
    func canLearn(from recording: Recording, speaker index: Int) -> Bool {
        guard let result = recording.result, !recording.audioDeleted else {
            return false
        }
        let parts = VoiceParts.parts(of: index, in: result) { _ in tr("someone", "다른 사람") }.filter(\.isClear)
        return VoiceParts.seconds(parts) >= VoiceParts.minimumToLearn
    }

    private func learn(_ parts: [VoicePart], audioPath: String, person: UUID, source: String, recordingID: UUID?) async throws {
        let result = try await engine.run(.embedParts(PartsJob(path: audioPath, parts: parts.map(\.range)))) { _ in }
        guard case .voice(let voice) = result else {
            throw EngineError.failed("Unexpected engine result.")
        }
        try FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
        let clipURL = clipsDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        _ = try Self.exportSample(of: parts.map(\.range), from: URL(fileURLWithPath: audioPath), to: clipURL)
        try library.save(VoiceClip(
            personID: person,
            source: source,
            audioPath: clipURL.path,
            duration: voice.seconds,
            embedding: voice.embedding,
            embeddingModelID: voice.embeddingModelID,
            parts: parts.count,
            recordingID: recordingID
        ))
    }

    /// Clears the screen and removes the working copy of an audio file.
    func reset() {
        stopPlaying()
        task?.cancel()
        task = nil
        if let fileCopy {
            try? FileManager.default.removeItem(at: fileCopy)
        }
        fileCopy = nil
        phase = .idle
        title = ""
        subtitle = ""
        voices = []
        recordingID = nil
        selected = nil
        kept = [:]
        added = []
        addError = nil
    }

    /// Writes up to 20 s of the longest parts, so the sample can be played back in People.
    static func exportSample(of parts: [TimeRange], from source: URL, to target: URL) throws -> Double {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let output = try AVAudioFile(
            forWriting: target,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        var written = 0.0
        for part in parts.sorted(by: { $0.duration > $1.duration }) where written < 20 {
            let length = min(part.duration, 20 - written)
            let frames = AVAudioFrameCount(length * format.sampleRate)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
                continue
            }
            input.framePosition = AVAudioFramePosition(part.start * format.sampleRate)
            try input.read(into: buffer, frameCount: frames)
            try output.write(from: buffer)
            written += Double(buffer.frameLength) / format.sampleRate
        }
        output.close()
        return written
    }
}
