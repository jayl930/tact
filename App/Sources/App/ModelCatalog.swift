import CryptoKit
import Foundation
import Observation
import os
import Synchronization
import TactEngineKit

/// Transcription models Tact can download: Cohere Transcribe 2 converted for transcribe2kr.cpp.
struct ModelInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let size: String
    let isRecommended: Bool
    /// File name in the Hugging Face repo.
    let file: String
    let sha256: String
    /// Attendee names as hotwords help the 2B model only.
    let usesHotwords: Bool
    /// Its encoder for the Neural Engine, which makes it faster and cooler. Optional: without it the GPU does all.
    var encoder: EncoderInfo?

    var url: URL {
        // One fixed revision, so a later change in the repo can't break the check against `sha256`.
        ModelCatalog.repository.appendingPathComponent("resolve/943fb874e70bb41db5c71fc56df53d3ec7dac328/\(file)")
    }
}

/// Core ML models for part of a transcription model, in one zip archive.
struct EncoderInfo: Hashable, Sendable {
    let id: String
    let size: String
    /// With the model it belongs to, which is deleted together with it.
    let sizeWithModel: String
    let file: String
    let sha256: String

    var url: URL {
        ModelCatalog.repository.appendingPathComponent("resolve/f8716db4740c722d51858f0eb77df117d8d0f8ad/\(file)")
    }
}

enum ModelCatalog {
    /// The Hugging Face repo with the converted files.
    static let repository = URL(string: "https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF")
        ?? URL(fileURLWithPath: "/")

    static let all: [ModelInfo] = [
        ModelInfo(id: "cohere-2b-q8", name: "Cohere Transcribe 2", size: "2.3 GB",
                  isRecommended: true,
                  file: "cohere-transcribe-2.0-q8_0.gguf",
                  sha256: "90a99ffab79ed550bfed674e493520d105e516be1cbc1fa34d27737587652dec", usesHotwords: true,
                  encoder: EncoderInfo(
                      id: "cohere-2b-encoder", size: "1.8 GB", sizeWithModel: "4.1 GB",
                      file: "cohere-transcribe-2.0-encoder-coreml.zip",
                      sha256: "aea892abc2babd5d27e940c3869173d88c1254f4ce87b16c47dc163dd3b6b874"
                  )),
        ModelInfo(id: "cohere-nano-q8", name: "Cohere Transcribe 2 Nano", size: "0.5 GB",
                  isRecommended: false,
                  file: "cohere-transcribe-2.0-nano-q8_0.gguf",
                  sha256: "d3adf46c17129bd49a59960ea5c5f044365891a8473158558a45159d53b5a142", usesHotwords: false),
    ]

    static let recommended = all[0]

    static func info(_ id: String) -> ModelInfo {
        all.first { $0.id == id } ?? recommended
    }
}

/// Installs and finds the models. Tact needs both the speaker models and the chosen transcription
/// model before it can transcribe; the setup guide installs them at first launch.
@MainActor
@Observable
final class ModelStore {
    /// A transcription model on its way, or how far it got before it stopped.
    struct Download {
        fileprivate(set) var received: Int64 = 0
        fileprivate(set) var total: Int64 = 0
        /// When and where this attempt began, for its speed.
        fileprivate var started: (at: Date, received: Int64)?

        var fraction: Double { total > 0 ? Double(received) / Double(total) : 0 }

        /// Nil until there is enough to go by.
        var secondsLeft: Double? {
            guard let started, received > started.received else {
                return nil
            }
            let seconds = Date().timeIntervalSince(started.at)
            return seconds < 5 ? nil : Double(total - received) * seconds / Double(received - started.received)
        }

        fileprivate mutating func update(received: Int64, total: Int64) {
            self.received = received
            self.total = total
            if started == nil {
                started = (Date(), received)
            }
        }
    }

    /// Downloads by the id of the transcription model or of its encoder.
    private(set) var downloading: [String: Download] = [:]
    /// Install progress of the speaker models, nil when idle.
    private(set) var speakerProgress: Double?
    /// Downloads that stopped before they finished, until they are tried again.
    private(set) var stopped: [String: Download] = [:]
    private(set) var speakerFailed = false
    /// The last download failed because the disk is full, not the connection.
    private(set) var outOfSpace = false
    /// Bumped whenever files change, so views re-read what is installed.
    private var changes = 0

    let directory: URL
    let speakerDirectory: URL
    @ObservationIgnored private let engine: EngineClient
    @ObservationIgnored private let defaults: UserDefaults
    /// What is needed to pick a stopped download up again, by model id. Gone when Tact quits.
    @ObservationIgnored private var resumeData: [String: Data] = [:]
    /// Called whenever the installed models may have changed, so waiting recordings can start.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Models")

    /// `speakerDirectory` must match the engine's `FluidDiarizer.modelsDirectory`.
    init(directory: URL, speakerDirectory: URL, engine: EngineClient, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.speakerDirectory = speakerDirectory
        self.engine = engine
        self.defaults = defaults
    }

    func folder(for id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true)
    }

    func isInstalled(_ id: String) -> Bool {
        _ = changes
        return FileManager.default.fileExists(atPath: folder(for: id).appendingPathComponent("model.bin").path)
    }

    /// FluidAudio's offline diarizer: four Core ML models and the PLDA parameters.
    var speakerModelsInstalled: Bool {
        _ = changes
        let root = speakerDirectory.appendingPathComponent("speaker-diarization", isDirectory: true)
        let required = ["Segmentation", "FBank", "Embedding", "PldaRho"].map { "\($0).mlmodelc/coremldata.bin" }
            + ["plda-parameters.json"]
        return required.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    /// Ready to transcribe with `modelID`.
    func isReady(modelID: String) -> Bool {
        speakerModelsInstalled && isInstalled(modelID)
    }

    func installSpeakerModels() {
        guard speakerProgress == nil else {
            return
        }
        speakerProgress = 0
        speakerFailed = false
        outOfSpace = false
        Task {
            do {
                _ = try await engine.run(.installSpeakerModels(UUID())) { progress in
                    Task { @MainActor in
                        if self.speakerProgress != nil {
                            self.speakerProgress = progress.fraction
                        }
                    }
                }
            } catch {
                logger.error("Speaker models failed: \(error.localizedDescription, privacy: .public)")
                speakerFailed = true
                // They take about 20 MB, and some more while they are unpacked.
                outOfSpace = lacksSpace(for: 50_000_000)
            }
            speakerProgress = nil
            changes += 1
            onChange?()
        }
    }

    /// The model, then its encoder for the Neural Engine. Tact opens after the first; the second goes on
    /// in the background.
    func download(_ model: ModelInfo) {
        fetch(model.url, as: model.id, sha256: model.sha256) { [folder = folder(for: model.id)] file in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent("model.bin")
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: file, to: destination)
        } then: {
            self.downloadEncoder(of: model)
        }
    }

    func encoderFolder(for id: String) -> URL {
        folder(for: id).appendingPathComponent("coreml-encoder", isDirectory: true)
    }

    /// What deleting it frees and using it again downloads.
    func installedSize(of model: ModelInfo) -> String {
        hasEncoder(model.id) ? model.encoder?.sizeWithModel ?? model.size : model.size
    }

    func hasEncoder(_ id: String) -> Bool {
        _ = changes
        return FileManager.default.fileExists(atPath: encoderFolder(for: id).appendingPathComponent("encoder.json").path)
    }

    func downloadEncoder(of model: ModelInfo) {
        guard let encoder = model.encoder, isInstalled(model.id), !hasEncoder(model.id) else {
            return
        }
        defaults.set(model.id, forKey: Self.unfinishedEncoder)
        fetch(encoder.url, as: encoder.id, sha256: encoder.sha256) { [folder = folder(for: model.id)] file in
            // The model may have been deleted in the meantime.
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("model.bin").path) else {
                throw EngineError.failed("The model is gone.")
            }
            // Unpacked beside its place first, so a folder that is there is complete.
            let unpacked = folder.appendingPathComponent("unpacking", isDirectory: true)
            try? FileManager.default.removeItem(at: unpacked)
            defer { try? FileManager.default.removeItem(at: unpacked) }
            try Self.unpack(file, into: unpacked)
            let destination = folder.appendingPathComponent("coreml-encoder", isDirectory: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: unpacked.appendingPathComponent("coreml-encoder"), to: destination)
        } then: {
            self.defaults.removeObject(forKey: Self.unfinishedEncoder)
        }
    }

    /// Goes on with an encoder that was still downloading when Tact quit: nothing on screen says it is missing.
    func finishEncoder() {
        if let id = defaults.string(forKey: Self.unfinishedEncoder) {
            downloadEncoder(of: ModelCatalog.info(id))
        }
    }

    /// The model whose encoder was asked for and isn't there yet.
    private static let unfinishedEncoder = "unfinishedEncoder"

    /// Downloads a file, checks it and hands it to `install`. `key` names it in `downloading` and `stopped`.
    private func fetch(
        _ url: URL,
        as key: String,
        sha256: String,
        install: @escaping @Sendable (URL) throws -> Void,
        then: (@MainActor () -> Void)? = nil
    ) {
        guard downloading[key] == nil else {
            return
        }
        outOfSpace = false
        downloading[key] = stopped.removeValue(forKey: key).map {
            Download(received: $0.received, total: $0.total)
        } ?? Download()
        let resume = resumeData.removeValue(forKey: key)
        Task {
            var installed = false
            do {
                let temp = try await Self.fetch(url, resume: resume) { received, total in
                    Task { @MainActor in
                        self.downloading[key]?.update(received: received, total: total)
                    }
                }
                defer { try? FileManager.default.removeItem(at: temp) }
                guard try await Self.sha256(of: temp) == sha256 else {
                    throw EngineError.failed("The download was damaged.")
                }
                try await Task.detached(priority: .utility) { try install(temp) }.value
                installed = true
            } catch {
                logger.error("Download failed: \(error.localizedDescription, privacy: .public)")
                if let download = downloading[key], download.total > 0 {
                    outOfSpace = lacksSpace(for: max(download.total - download.received, 100_000_000))
                }
                resumeData[key] = (error as? URLError)?.downloadTaskResumeData
                stopped[key] = resumeData[key] == nil ? Download() : downloading[key]
            }
            downloading[key] = nil
            changes += 1
            onChange?()
            if installed {
                then?()
            }
        }
    }

    private nonisolated static func unpack(_ archive: URL, into folder: URL) throws {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, folder.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw EngineError.failed("The download could not be unpacked.")
        }
    }

    private func lacksSpace(for bytes: Int64) -> Bool {
        let home = directory.deletingLastPathComponent()
        guard let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage else {
            return false
        }
        return free < bytes
    }

    /// Looks at the disk again, in case a model was removed outside Tact.
    func refresh() {
        changes += 1
        onChange?()
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
        if defaults.string(forKey: Self.unfinishedEncoder) == id {
            defaults.removeObject(forKey: Self.unfinishedEncoder)
        }
        changes += 1
    }

    /// Downloads to a temporary file that the caller owns, going on from `resume` when there is one.
    nonisolated static func fetch(
        _ url: URL,
        resume: Data?,
        progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void
    ) async throws -> URL {
        let session = URLSession.shared
        let task = resume.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        let file = try await FileDownload(progress).run(task)
        // 206 is the rest of a resumed file.
        if let status = (task.response as? HTTPURLResponse)?.statusCode, status == 200 || status == 206 {
            return file
        }
        try? FileManager.default.removeItem(at: file)
        guard resume == nil else {
            // The link behind the first attempt has expired. Start over.
            return try await fetch(url, resume: nil, progress: progress)
        }
        throw EngineError.failed("The server refused the download.")
    }

    private nonisolated static func sha256(of file: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }
}

/// One download to a file, reporting as it goes. The async `URLSession.download` never reports progress.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<URL, any Error>?
        var file: Result<URL, any Error>?
        var lastReport: ContinuousClock.Instant?
    }

    private let state = Mutex(State())
    private let progress: @Sendable (_ received: Int64, _ total: Int64) -> Void

    init(_ progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void) {
        self.progress = progress
    }

    func run(_ task: URLSessionDownloadTask) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock { $0.continuation = continuation }
            task.delegate = self
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            return
        }
        // URLSession calls this for every few kilobytes; ten updates a second are plenty for the bar.
        let now = ContinuousClock.now
        let due = state.withLock { state in
            guard state.lastReport.map({ now - $0 >= .milliseconds(100) }) ?? true else {
                return false
            }
            state.lastReport = now
            return true
        }
        if due || totalBytesWritten == totalBytesExpectedToWrite {
            progress(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system deletes the file when this returns; keep it.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = Result {
            try FileManager.default.moveItem(at: location, to: kept)
            return kept
        }
        state.withLock { $0.file = file }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let state = state.withLock { $0 }
        state.continuation?.resume(with: error.map(Result.failure) ?? state.file ?? .failure(URLError(.cannotCreateFile)))
    }
}
