import CryptoKit
import Foundation
import Observation
import os
import Synchronization
import TactCore
import TactEngineKit

/// Transcription models Tact can download: Cohere Transcribe 2 converted for transcribe2kr.cpp. The 2B comes
/// twice: for the Neural Engine, where its encoder is a Core ML part and the model file has none, and for the GPU.
struct ModelInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// Where it runs, shown after the name: "Neural Engine" or "GPU".
    let variant: String?
    let size: String
    let file: ModelFile
    /// Attendee names as hotwords help the 2B model only.
    let usesHotwords: Bool
    /// The Core ML encoder it always runs with. The model file has no encoder of its own, so it never uses the GPU for it.
    var encoder: ModelFile?

    var files: [ModelFile] { [file] + (encoder.map { [$0] } ?? []) }
}

/// One file in the Hugging Face repo, at a fixed revision so a later change there can't break the check
/// against `sha256`.
struct ModelFile: Hashable, Sendable {
    let name: String
    let revision: String
    let sha256: String
    let bytes: Int64
    /// What it takes beside the archive once unpacked; nothing for a file used as it comes.
    var unpacked: Int64 = 0

    var url: URL {
        ModelCatalog.repository.appendingPathComponent("resolve/\(revision)/\(name)")
    }
}

enum ModelCatalog {
    /// The Hugging Face repo with the converted files.
    static let repository = URL(string: "https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF")
        ?? URL(fileURLWithPath: "/")

    static let neuralEngine = ModelInfo(
        id: "cohere-2b-ne", name: "Cohere Transcribe 2", variant: "Neural Engine", size: "2.0 GB",
        file: ModelFile(name: "cohere-transcribe-2.0-q8_0-no-encoder.gguf",
                        revision: "206b2df951214d2a94f35412ad7477baafed5263",
                        sha256: "25e2d7fb2d5f4663c033d2013324ac4937447067c289f691d706911d4994bb56", bytes: 192_306_752),
        usesHotwords: true,
        encoder: ModelFile(name: "cohere-transcribe-2.0-encoder-coreml.zip",
                           revision: "f8716db4740c722d51858f0eb77df117d8d0f8ad",
                           sha256: "aea892abc2babd5d27e940c3869173d88c1254f4ce87b16c47dc163dd3b6b874", bytes: 1_790_391_565,
                           unpacked: 1_980_047_360)
    )

    static let gpu = ModelInfo(
        id: "cohere-2b-q8", name: "Cohere Transcribe 2", variant: "GPU", size: "2.3 GB",
        file: ModelFile(name: "cohere-transcribe-2.0-q8_0.gguf",
                        revision: "943fb874e70bb41db5c71fc56df53d3ec7dac328",
                        sha256: "90a99ffab79ed550bfed674e493520d105e516be1cbc1fa34d27737587652dec", bytes: 2_295_393_568),
        usesHotwords: true
    )

    static let all: [ModelInfo] = [
        neuralEngine,
        gpu,
        ModelInfo(id: "cohere-nano-q8", name: "Cohere Transcribe 2 Nano", variant: nil, size: "0.5 GB",
                  file: ModelFile(name: "cohere-transcribe-2.0-nano-q8_0.gguf",
                                  revision: "943fb874e70bb41db5c71fc56df53d3ec7dac328",
                                  sha256: "d3adf46c17129bd49a59960ea5c5f044365891a8473158558a45159d53b5a142",
                                  bytes: 494_045_792),
                  usesHotwords: false),
    ]

    static let recommended = neuralEngine

    /// The one to suggest when the disk is nearly full.
    static var smallest: ModelInfo { all.min { $0.file.bytes + ($0.encoder?.bytes ?? 0) < $1.file.bytes + ($1.encoder?.bytes ?? 0) } ?? recommended }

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
        var isComplete: Bool { total > 0 && received >= total }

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

    /// Downloads by model id. Received and total count all of the model's files.
    private(set) var downloading: [String: Download] = [:]
    /// Install progress of the speaker models, nil when idle.
    private(set) var speakerProgress: Double?
    /// Downloads that stopped before they finished, until they are tried again.
    private(set) var stopped: [String: Download] = [:]
    private(set) var speakerFailed = false
    /// The last download didn't start or failed because the disk is too full, not because of the connection.
    private(set) var shortage: ModelShortage?
    var outOfSpace: Bool { shortage != nil }
    /// The downloads under way, by model id, to cancel them.
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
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

    /// Where a file being downloaded grows, kept when Tact quits or the connection drops so the next try
    /// goes on from there. Named by its checksum, so a newer file never continues an older one.
    func partial(_ file: ModelFile) -> URL {
        directory.appendingPathComponent(".partial", isDirectory: true).appendingPathComponent(file.sha256)
    }

    private func hasPartial(_ model: ModelInfo) -> Bool {
        model.files.contains { FileManager.default.fileExists(atPath: partial($0).path) }
    }

    /// Goes on with downloads that Tact was quit during, at launch.
    func resumeUnfinished() {
        for model in ModelCatalog.all where !isInstalled(model.id) && hasPartial(model) {
            if !speakerModelsInstalled {
                installSpeakerModels()
            }
            download(model)
        }
    }

    /// Another model was picked instead: what arrived of the others makes room for it, and is not gone on
    /// with at the next launch.
    func dropUnfinished(except id: String) {
        for model in ModelCatalog.all where model.id != id && downloading[model.id] == nil {
            stopped[model.id] = nil
            for file in model.files {
                try? FileManager.default.removeItem(at: partial(file))
            }
        }
    }

    /// Its model file and, for the Neural Engine, its encoder are in place.
    func isInstalled(_ id: String) -> Bool {
        _ = changes
        return modelDirectory(for: id) != nil && (ModelCatalog.info(id).encoder == nil || hasEncoder(id))
    }

    /// The folder whose `model.bin` the engine loads. The Neural Engine version can load the GPU version's file
    /// too, with its encoder blocks unused: a Mac that used the Neural Engine before the two were apart runs
    /// on that until its own file is in.
    func modelDirectory(for id: String) -> URL? {
        _ = changes
        let candidates = id == ModelCatalog.neuralEngine.id ? [id, ModelCatalog.gpu.id] : [id]
        return candidates.map(folder(for:)).first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("model.bin").path)
        }
    }

    func hasOwnFile(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: id).appendingPathComponent("model.bin").path)
    }

    /// Deleting it would leave the version in use without a model file.
    func isNeeded(_ id: String, using modelID: String) -> Bool {
        _ = changes
        return id == modelID
            || (id == ModelCatalog.gpu.id && modelID == ModelCatalog.neuralEngine.id && !hasOwnFile(modelID))
    }

    /// FluidAudio's offline diarizer: four Core ML models and the PLDA parameters.
    var speakerModelsInstalled: Bool {
        _ = changes
        let root = speakerDirectory.appendingPathComponent("speaker-diarization", isDirectory: true)
        let required = ["Segmentation", "FBank", "Embedding", "PldaRho"].map { "\($0).mlmodelc/coremldata.bin" }
            + ["plda-parameters.json"]
        return required.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    /// Whether macOS prepared the encoder of `modelID` on this Mac once. Set by the app.
    @ObservationIgnored var wasPrepared: (String) -> Bool = { _ in true }

    /// Ready to transcribe with `modelID`: installed, and for the Neural Engine prepared once.
    func isReady(modelID: String) -> Bool {
        speakerModelsInstalled && isInstalled(modelID) && wasPrepared(modelID)
    }

    func installSpeakerModels() {
        guard speakerProgress == nil else {
            return
        }
        speakerProgress = 0
        speakerFailed = false
        shortage = nil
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
                // They take about 20 MB, and some more while they are unpacked. With enough for them, what the
                // transcription model's download found stays.
                shortage = lack(of: 50_000_000) ?? shortage
            }
            speakerProgress = nil
            changes += 1
            onChange?()
        }
    }

    /// Whatever the model still lacks: its file, then its encoder for the Neural Engine. Doesn't start when
    /// the disk has no room for all of it.
    func download(_ model: ModelInfo) {
        guard downloading[model.id] == nil else {
            return
        }
        let folder = folder(for: model.id)
        let whole = model.files.reduce(0) { $0 + $1.bytes }
        // Left there when Tact quit while unpacking, it would take the room that is looked for next.
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("unpacking", isDirectory: true))
        shortage = lack(of: spaceNeeded(for: model))
        guard shortage == nil else {
            stopped[model.id] = stopped[model.id] ?? Download(received: whole - bytesMissing(of: model), total: whole)
            return
        }
        var parts: [(file: ModelFile, install: @Sendable (URL) throws -> Void)] = []
        if !hasOwnFile(model.id) {
            parts.append((model.file, { file in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let destination = folder.appendingPathComponent("model.bin")
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: file, to: destination)
            }))
        }
        if let encoder = model.encoder, !hasEncoder(model.id) {
            parts.append((encoder, { file in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // Unpacked beside its place first, so a folder that is there is complete.
                let unpacked = folder.appendingPathComponent("unpacking", isDirectory: true)
                try? FileManager.default.removeItem(at: unpacked)
                defer { try? FileManager.default.removeItem(at: unpacked) }
                try Self.unpack(file, into: unpacked)
                let destination = folder.appendingPathComponent("coreml-encoder", isDirectory: true)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: unpacked.appendingPathComponent("coreml-encoder"), to: destination)
            }))
        }
        var before = whole - parts.reduce(0) { $0 + $1.file.bytes }
        func next() {
            guard !parts.isEmpty else {
                return
            }
            let part = parts.removeFirst()
            let offset = before
            before += part.file.bytes
            fetch(part.file, as: model.id, before: offset, whole: whole, install: part.install, then: next)
        }
        next()
    }

    func encoderFolder(for id: String) -> URL {
        folder(for: id).appendingPathComponent("coreml-encoder", isDirectory: true)
    }

    func hasEncoder(_ id: String) -> Bool {
        _ = changes
        return FileManager.default.fileExists(atPath: encoderFolder(for: id).appendingPathComponent("encoder.json").path)
    }

    /// Before the Neural Engine and GPU versions were apart, the encoder sat in the GPU version's folder and a
    /// switch picked where it ran. Moves it to the Neural Engine version, which a Mac that had the switch on
    /// now uses, and fetches that version's own file in the background. Returns the model to use, which is one
    /// that is installed whenever there is one: an update never leads back to the setup.
    func moveOldEncoder(modelID: String, usedNeuralEngine: Bool) -> String {
        let old = encoderFolder(for: ModelCatalog.gpu.id)
        guard FileManager.default.fileExists(atPath: old.appendingPathComponent("encoder.json").path) else {
            return installed(insteadOf: modelID)
        }
        let id = ModelCatalog.neuralEngine.id
        do {
            try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: encoderFolder(for: id))
            try FileManager.default.moveItem(at: old, to: encoderFolder(for: id))
        } catch {
            logger.error("Moving the encoder failed: \(error.localizedDescription, privacy: .public)")
            return installed(insteadOf: modelID)
        }
        changes += 1
        // The switch was off, so the encoder may never have been prepared here.
        if !usedNeuralEngine, modelID == id, hasOwnFile(ModelCatalog.gpu.id) {
            return ModelCatalog.gpu.id
        }
        let switching = modelID == ModelCatalog.gpu.id && usedNeuralEngine
        if switching {
            download(ModelCatalog.neuralEngine)
        }
        return switching ? id : installed(insteadOf: modelID)
    }

    /// `modelID`, or another model that is installed when that one isn't. Someone who never picked a model
    /// has none saved, and gets today's recommended one, which may not be the one they downloaded.
    private func installed(insteadOf modelID: String) -> String {
        isInstalled(modelID) ? modelID : ModelCatalog.all.first { isInstalled($0.id) }?.id ?? modelID
    }

    /// Goes on with the Neural Engine version's own file when it runs on the GPU version's for now: nothing on
    /// screen says it is missing.
    func finishNeuralEngine(modelID: String) {
        let model = ModelCatalog.neuralEngine
        if modelID == model.id, hasEncoder(model.id), !hasOwnFile(model.id) {
            download(model)
        }
    }

    /// Downloads a file, checks it and hands it to `install`. `key` names it in `downloading` and `stopped`.
    /// `before` of `whole` bytes are in place already.
    private func fetch(
        _ file: ModelFile,
        as key: String,
        before: Int64,
        whole: Int64,
        install: @escaping @Sendable (URL) throws -> Void,
        then: (@MainActor () -> Void)? = nil
    ) {
        downloading[key] = stopped.removeValue(forKey: key).map {
            Download(received: $0.received, total: $0.total)
        } ?? Download(received: before, total: whole)
        let partial = partial(file)
        tasks[key] = Task {
            // Keeps the Mac awake until all of it is in place.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Downloading a model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var installed = false
            do {
                let temp = try await Self.fetchThroughLosses(file.url, to: partial) { received, _ in
                    Task { @MainActor in
                        self.downloading[key]?.update(received: before + received, total: whole)
                    }
                }
                guard try await Self.sha256(of: temp) == file.sha256 else {
                    try? FileManager.default.removeItem(at: temp)
                    throw EngineError.failed("The downloaded file was damaged.")
                }
                try Task.checkCancellation()
                try await Task.detached(priority: .utility) { try install(temp) }.value
                try? FileManager.default.removeItem(at: temp)
                // Its next part isn't started either.
                if !isInstalled(key) {
                    try Task.checkCancellation()
                }
                installed = true
            } catch where Task.isCancelled {
                // What is gone on with at the next launch goes by what has arrived, so none of it stays.
                discard(key)
            } catch {
                logger.error("Download failed: \(error.localizedDescription, privacy: .public)")
                // Unpacking needs room too, after all has arrived. With enough, what the speaker models found stays.
                shortage = lack(of: spaceNeeded(for: ModelCatalog.info(key))) ?? shortage
                stopped[key] = downloading[key] ?? Download()
            }
            downloading[key] = nil
            tasks[key] = nil
            changes += 1
            onChange?()
            if installed {
                then?()
            }
        }
    }

    /// Ends a download as if it had never been started. Not once all has arrived: it is put in place then.
    func cancel(_ id: String) {
        if downloading[id]?.isComplete == false {
            tasks[id]?.cancel()
        }
    }

    /// Removes what has arrived of a model, but never one that works, as while only its own file was on the way.
    private func discard(_ id: String) {
        guard isInstalled(id) else {
            delete(id)
            return
        }
        for file in ModelCatalog.info(id).files {
            try? FileManager.default.removeItem(at: partial(file))
        }
    }

    private nonisolated static func unpack(_ archive: URL, into folder: URL) throws {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, folder.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw EngineError.failed("Couldn't unpack the downloaded file.")
        }
    }

    /// Looks at the disk again, in case a model was removed outside Tact.
    func refresh() {
        changes += 1
        onChange?()
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
        for file in ModelCatalog.info(id).files {
            try? FileManager.default.removeItem(at: partial(file))
        }
        changes += 1
    }

    /// Downloads `url` into `file`, going on from what is in it already. Returns `file` once complete.
    /// `received` counts the bytes in the file, including those from earlier tries.
    nonisolated static func fetch(
        _ url: URL,
        to file: URL,
        progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        let have = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        var request = URLRequest(url: url)
        if have > 0 {
            request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range")
        }
        try await FileDownload(file: file, have: have, progress: progress).run(URLSession.shared.dataTask(with: request))
        return file
    }

    private nonisolated static func sha256(of file: URL) async throws -> String {
        let hashing = Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
        return try await withTaskCancellationHandler { try await hashing.value } onCancel: { hashing.cancel() }
    }
}

/// One download into a file that may hold its start already, reporting as it goes.
private final class FileDownload: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, any Error>?
        var handle: FileHandle?
        var received: Int64 = 0
        var total: Int64 = 0
        var failure: (any Error)?
        var lastReport: ContinuousClock.Instant?
    }

    private let state = Mutex(State())
    private let file: URL
    private let have: Int64
    private let progress: @Sendable (_ received: Int64, _ total: Int64) -> Void

    init(file: URL, have: Int64, progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void) {
        self.file = file
        self.have = have
        self.progress = progress
    }

    func run(_ task: URLSessionDataTask) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.withLock { $0.continuation = continuation }
                task.delegate = self
                task.resume()
                if Task.isCancelled {
                    task.cancel()
                }
            }
        } onCancel: {
            // Cancelled before it was resumed, it would end without a word to its delegate.
            if task.state != .suspended {
                task.cancel()
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let expected = max(response.expectedContentLength, 0)
        do {
            switch status {
            case 206:
                // The rest of the file, after what is in it.
                let handle = try FileHandle(forWritingTo: file)
                try handle.seekToEnd()
                state.withLock { $0.handle = handle; $0.received = have; $0.total = have + expected }
            case 200:
                // The whole file: the server ignored the range, or there was nothing yet.
                let handle = try FileHandle(forWritingTo: file)
                try handle.truncate(atOffset: 0)
                state.withLock { $0.handle = handle; $0.received = 0; $0.total = expected }
            case 416:
                // Asked for bytes past the end: the file is all there. The checksum decides.
                return .cancel
            default:
                throw EngineError.failed("The server refused the download.")
            }
        } catch {
            state.withLock { $0.failure = error }
            return .cancel
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let now = ContinuousClock.now
        let report: (Int64, Int64)? = state.withLock { state in
            guard let handle = state.handle, state.failure == nil else {
                return nil
            }
            do {
                try handle.write(contentsOf: data)
            } catch {
                state.failure = error
                dataTask.cancel()
                return nil
            }
            state.received += Int64(data.count)
            // Data comes every few kilobytes; ten updates a second are plenty for the bar.
            guard state.lastReport.map({ now - $0 >= .milliseconds(100) }) ?? true || state.received == state.total else {
                return nil
            }
            state.lastReport = now
            return state.total > 0 ? (state.received, state.total) : nil
        }
        if let report {
            progress(report.0, report.1)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let state = state.withLock { state in
            try? state.handle?.close()
            state.handle = nil
            return state
        }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        if let failure = state.failure {
            state.continuation?.resume(throwing: failure)
        } else if status == 416 {
            state.continuation?.resume()
        } else if let error {
            state.continuation?.resume(throwing: error)
        } else {
            state.continuation?.resume()
        }
    }
}
