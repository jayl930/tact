import AVFoundation
import Foundation
import Observation
import os
import TactCore
import TactEngineKit

/// People › Teach voices: split an audio file by speaker, let the user name each one, save voiceprints.
@MainActor
@Observable
final class VoiceTeacher {
    enum Phase: Equatable {
        case idle
        case analyzing(Double)
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var sourceName = ""
    private(set) var speakers: [ClipSpeaker] = []
    private(set) var embeddingModelID = ""
    private(set) var duration: Double = 0
    /// Speaker index -> person. Unassigned speakers are skipped.
    var assignments: [Int: UUID] = [:]
    /// The speaker whose sample is playing, if any.
    private(set) var playing: Int?

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let engine: any Engine
    @ObservationIgnored private let clipsDirectory: URL
    @ObservationIgnored private var sourceURL: URL?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var playStop: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "VoiceTeacher")

    init(library: Library, engine: any Engine, clipsDirectory: URL) {
        self.library = library
        self.engine = engine
        self.clipsDirectory = clipsDirectory
    }

    func analyze(_ url: URL) {
        reset()
        sourceName = url.deletingPathExtension().lastPathComponent
        phase = .analyzing(0)
        task = Task {
            do {
                // The helper only reads from Application Support, so copy the file there first.
                let sources = clipsDirectory.appendingPathComponent("Sources", isDirectory: true)
                try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
                let copy = sources.appendingPathComponent("\(UUID().uuidString).\(url.pathExtension)")
                duration = try await FileCopy.copy(url, to: copy)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: copy)
                    return
                }
                sourceURL = copy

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
                speakers = clip.speakers
                embeddingModelID = clip.embeddingModelID
                phase = .ready
            } catch {
                // Closed while analyzing: reset already cleared the screen.
                if !Task.isCancelled {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// Saves one voice clip per assigned speaker, then clears the screen.
    func save() throws {
        guard let sourceURL else {
            return
        }
        try FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
        for speaker in speakers {
            guard let person = assignments[speaker.index] else {
                continue
            }
            let clipURL = clipsDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
            let seconds = try Self.exportSample(of: speaker, from: sourceURL, to: clipURL)
            try library.save(VoiceClip(
                personID: person,
                source: sourceName,
                audioPath: clipURL.path,
                duration: seconds,
                embedding: speaker.embedding,
                embeddingModelID: embeddingModelID
            ))
        }
        reset()
    }

    /// Plays a few seconds of the speaker's longest part, so they can be told apart before naming.
    /// Pressing it again, or another speaker's, stops it.
    func togglePlay(_ speaker: ClipSpeaker) {
        let wasPlaying = playing
        stopPlaying()
        guard wasPlaying != speaker.index, let sourceURL,
              let turn = speaker.turns.max(by: { $0.duration < $1.duration }),
              let player = try? AVAudioPlayer(contentsOf: sourceURL) else {
            return
        }
        player.currentTime = turn.start
        player.play()
        self.player = player
        playing = speaker.index
        let seconds = min(turn.duration, 8)
        playStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else {
                return
            }
            self?.stopPlaying()
        }
    }

    private func stopPlaying() {
        playStop?.cancel()
        playStop = nil
        player?.stop()
        player = nil
        playing = nil
    }

    /// Clears the screen and removes the working copy of the source file.
    func reset() {
        stopPlaying()
        task?.cancel()
        task = nil
        if let sourceURL {
            try? FileManager.default.removeItem(at: sourceURL)
        }
        phase = .idle
        speakers = []
        assignments = [:]
        sourceURL = nil
    }

    /// Writes up to 20 s of the speaker's longest turns, so the clip can be played back in People.
    static func exportSample(of speaker: ClipSpeaker, from source: URL, to target: URL) throws -> Double {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let output = try AVAudioFile(
            forWriting: target,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        var written = 0.0
        for turn in speaker.turns.sorted(by: { $0.duration > $1.duration }) where written < 20 {
            let length = min(turn.duration, 20 - written)
            let frames = AVAudioFrameCount(length * format.sampleRate)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
                continue
            }
            input.framePosition = AVAudioFramePosition(turn.start * format.sampleRate)
            try input.read(into: buffer, frameCount: frames)
            try output.write(from: buffer)
            written += Double(buffer.frameLength) / format.sampleRate
        }
        output.close()
        return written
    }
}
