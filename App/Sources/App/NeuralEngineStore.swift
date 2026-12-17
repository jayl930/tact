import Foundation
import Observation
import os
import TactEngineKit

/// Keeps the chosen model's Neural Engine part ready. macOS prepares it for about a minute after the
/// download, and again after an update of Tact or macOS; until that is done meetings use the GPU.
@MainActor
@Observable
final class NeuralEngineStore {
    /// How far the preparing is, nil when it isn't running.
    private(set) var progress: Double?
    private(set) var failed = false
    /// What was prepared last, also in the defaults.
    private var prepared: EncoderStamp?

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

    var isReady: Bool { encoderDirectory != nil }

    /// For a meeting that starts now; nil runs it on the GPU.
    var encoderDirectory: String? {
        EncoderStamp.usableDirectory(now: stamp, prepared: prepared, isOn: settings.usesNeuralEngine)
    }

    /// Prepares the encoder when this Mac, this version of Tact and these files need it and it is turned on.
    func prepare() {
        guard progress == nil, settings.usesNeuralEngine, let stamp, stamp != prepared else {
            return
        }
        progress = 0
        failed = false
        Task {
            do {
                _ = try await engine.run(.prepareEncoder(EncoderJob(directory: stamp.directory))) { update in
                    Task { @MainActor in
                        if self.progress != nil {
                            self.progress = update.fraction
                        }
                    }
                }
                prepared = stamp
                defaults.set(stamp.stored, forKey: "encoderPrepared")
            } catch {
                logger.error("Preparing failed: \(error.localizedDescription, privacy: .public)")
                failed = true
            }
            progress = nil
        }
    }

    /// What is installed now; nil without an encoder.
    private var stamp: EncoderStamp? {
        let id = settings.modelID
        guard let encoder = ModelCatalog.info(id).encoder, models.hasEncoder(id) else {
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
