import Foundation
import Observation
import os
import TactEngineKit

/// Keeps the Neural Engine version's encoder ready. macOS prepares it for a minute to a few after the
/// download, and again after an update of Tact or macOS; meetings wait while it does. A model picked in
/// Settings is prepared before it is used, so the one in use goes on until then.
@MainActor
@Observable
final class NeuralEngineStore {
    /// One at a time is prepared: the model in use, or the one that was picked to be used next.
    private struct Run {
        let modelID: String
        var progress = 0.0
    }

    private var running: Run?
    /// Picked in Settings, and used once it is prepared. Gone when Tact quits before that.
    @ObservationIgnored private var picked: String?
    /// How often preparing a model failed in a row, by its id, since another one was last put to use.
    private var failures: [String: Int] = [:]
    /// The model that was in use when `failures` began.
    @ObservationIgnored private var lastUsed: String?
    /// What was prepared last, also in the defaults.
    private var prepared: EncoderStamp?

    /// Called when preparing ends, so waiting recordings can start.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let models: ModelStore
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let engine: any Engine
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "NeuralEngine")

    init(models: ModelStore, settings: AppSettings, engine: any Engine, defaults: UserDefaults = .standard) {
        self.models = models
        self.settings = settings
        self.engine = engine
        self.defaults = defaults
        prepared = EncoderStamp(stored: defaults.data(forKey: "encoderPrepared"))
    }

    /// The encoder of the model in use, which always runs with it; nil for a model without one.
    var encoderDirectory: String? { installed(settings.modelID)?.directory }

    /// How far macOS is with an encoder, whichever model it is for; nil when it prepares none.
    var progress: Double? { running?.progress }

    /// Meetings wait while macOS prepares an encoder, also for a model that isn't in use yet.
    var isPreparing: Bool { running != nil }

    /// How far the preparing of this model is, nil when it isn't running.
    func progress(of id: String) -> Double? {
        running.flatMap { $0.modelID == id ? $0.progress : nil }
    }

    /// The last try to prepare this model failed, and none is running.
    func failed(_ id: String) -> Bool {
        failures[id] != nil && running?.modelID != id
    }

    /// The model in use failed again when it was tried once more: this Mac can't run this version.
    var needsOtherVersion: Bool { failures[settings.modelID, default: 0] > 1 }

    /// The encoder of the model in use was prepared on this Mac once, so a later update prepares it again in
    /// the background instead of sending the window back to the setup guide.
    var wasPrepared: Bool { !isNew(settings.modelID) }

    /// The encoder of this model was never prepared on this Mac. Without one there is nothing to prepare.
    private func isNew(_ id: String) -> Bool {
        installed(id).map { $0.encoder != prepared?.encoder } ?? false
    }

    /// Prepares the encoder of the model in use when this Mac, this version of Tact and these files need it.
    /// Called whenever the models may have changed, so it leaves one that failed alone: trying again is up to
    /// the person.
    func prepare() {
        if lastUsed != settings.modelID {
            lastUsed = settings.modelID
            failures = [:]
            // The latest choice counts.
            picked = nil
        }
        if !failed(settings.modelID) {
            retry()
        }
    }

    /// The same, also after it failed.
    func retry() {
        start(settings.modelID)
    }

    /// Switches to another model. One that has to be prepared first is used as soon as it is, and never when
    /// that fails; recordings that want transcribing wait meanwhile.
    func use(_ id: String) {
        guard isNew(id) else {
            // One that was picked before and is still being prepared isn't wanted any more.
            picked = nil
            settings.modelID = id
            return
        }
        picked = id
        start(id)
    }

    /// It was deleted: one that is downloaded again is tried like new.
    func forget(_ id: String) {
        failures[id] = nil
    }

    private func start(_ id: String) {
        guard running == nil, let encoder = installed(id), encoder != prepared else {
            return
        }
        running = Run(modelID: id)
        Task {
            do {
                _ = try await engine.run(.prepareEncoder(EncoderJob(directory: encoder.directory))) { update in
                    Task { @MainActor in
                        self.running?.progress = update.fraction
                    }
                }
                prepared = encoder
                defaults.set(encoder.stored, forKey: "encoderPrepared")
                failures[id] = nil
            } catch {
                logger.error("Preparing failed: \(error.localizedDescription, privacy: .public)")
                // Another model may be in use or picked by now.
                if id == settings.modelID || id == picked {
                    failures[id, default: 0] += 1
                }
            }
            running = nil
            if id == picked {
                picked = nil
                // Not after a failure, nor when it was deleted meanwhile.
                if encoder == prepared, encoder == installed(id) {
                    settings.modelID = id
                }
            }
            onChange?()
        }
    }

    /// The encoder this model has now, and for which Tact and macOS; nil without one.
    private func installed(_ id: String) -> EncoderStamp? {
        guard let encoder = ModelCatalog.info(id).encoder, models.isInstalled(id) else {
            return nil
        }
        return EncoderStamp(
            engine: Self.helperBuild,
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            directory: models.encoderFolder(for: id).path,
            encoder: encoder.sha256
        )
    }

    private static let helperBuild: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/TactEngine.xpc/Contents/MacOS/TactEngine")
        let date = try? helper.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return "\(version) \(Int(date?.timeIntervalSince1970 ?? 0))"
    }()
}
