import CryptoKit
import Foundation
import Observation
import os
import TactEngineKit

/// Transcription models Tact can download: Cohere Transcribe 2 converted for transcribe2kr.cpp.
struct ModelInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let size: String
    let noteEnglish: String
    let noteKorean: String
    /// File name in the Hugging Face repo.
    let file: String
    let sha256: String
    /// Attendee names as hotwords help the 2B model only.
    let usesHotwords: Bool

    @MainActor var note: String { tr(noteEnglish, noteKorean) }

    var url: URL {
        ModelCatalog.repository.appendingPathComponent("resolve/main/\(file)")
    }
}

enum ModelCatalog {
    /// The Hugging Face repo with the converted files.
    static let repository = URL(string: "https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF")
        ?? URL(fileURLWithPath: "/")

    static let all: [ModelInfo] = [
        ModelInfo(id: "cohere-2b-q8", name: "Cohere Transcribe 2", size: "2.3 GB",
                  noteEnglish: "Recommended. Most accurate.", noteKorean: "추천. 가장 정확합니다.",
                  file: "cohere-transcribe-2.0-q8_0.gguf",
                  sha256: "90a99ffab79ed550bfed674e493520d105e516be1cbc1fa34d27737587652dec", usesHotwords: true),
        ModelInfo(id: "cohere-nano-q8", name: "Cohere Transcribe 2 Nano", size: "0.5 GB",
                  noteEnglish: "Fastest. Less accurate.", noteKorean: "가장 빠릅니다. 정확도는 조금 낮습니다.",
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
    /// Download progress (0...1) by transcription model id.
    private(set) var downloading: [String: Double] = [:]
    /// Install progress of the speaker models, nil when idle.
    private(set) var speakerProgress: Double?
    private(set) var lastError: String?
    /// Bumped whenever files change, so views re-read what is installed.
    private var changes = 0

    let directory: URL
    let speakerDirectory: URL
    @ObservationIgnored private let engine: EngineClient
    /// Called whenever the installed models may have changed, so waiting recordings can start.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Models")

    /// `speakerDirectory` must match the engine's `FluidDiarizer.modelsDirectory`.
    init(directory: URL, speakerDirectory: URL, engine: EngineClient) {
        self.directory = directory
        self.speakerDirectory = speakerDirectory
        self.engine = engine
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
        lastError = nil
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
                lastError = tr("Couldn't install the speaker models. Check the connection and try again.",
                               "화자 모델을 설치하지 못했습니다. 인터넷 연결을 확인하고 다시 시도해 주세요.")
            }
            speakerProgress = nil
            changes += 1
            onChange?()
        }
    }

    func download(_ model: ModelInfo) {
        guard downloading[model.id] == nil else {
            return
        }
        downloading[model.id] = 0
        lastError = nil
        let target = folder(for: model.id)
        Task {
            do {
                let temp = try await Self.fetch(model.url) { fraction in
                    Task { @MainActor in
                        if self.downloading[model.id] != nil {
                            self.downloading[model.id] = fraction
                        }
                    }
                }
                defer { try? FileManager.default.removeItem(at: temp) }
                guard try await Self.sha256(of: temp) == model.sha256 else {
                    throw EngineError.failed("The download was damaged.")
                }
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                let destination = target.appendingPathComponent("model.bin")
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temp, to: destination)
            } catch {
                logger.error("Download failed: \(error.localizedDescription, privacy: .public)")
                lastError = tr("Couldn't download \(model.name). Check the connection and try again.",
                               "\(model.name)를 받지 못했습니다. 인터넷 연결을 확인하고 다시 시도해 주세요.")
            }
            downloading[model.id] = nil
            changes += 1
            onChange?()
        }
    }

    /// Looks at the disk again, in case a model was removed outside Tact.
    func refresh() {
        changes += 1
        onChange?()
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
        changes += 1
    }

    /// Downloads to a temporary file that the caller owns.
    private nonisolated static func fetch(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (temp, response) = try await URLSession.shared.download(from: url, delegate: DownloadProgress(progress))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: temp)
            throw EngineError.failed("The server refused the download.")
        }
        // The system deletes `temp` when this returns; keep a copy.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: temp, to: kept)
        return kept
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

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, Sendable {
    let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > 0 {
            report(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
