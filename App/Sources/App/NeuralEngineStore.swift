import Foundation
import Observation
import os
import TactEngineKit

/// Keeps the Neural Engine version's encoder ready. macOS prepares it for a minute to a few after the
/// download, and again after an update of Tact or macOS; meetings wait while it does.
@MainActor
@Observable
final class NeuralEngineStore {
    /// How far the preparing is, nil when it isn't running.
    private(set) var progress: Double?
    private(set) var failed = false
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
    var encoderDirectory: String? { stamp?.directory }

    /// Meetings wait while macOS prepares the encoder.
    var isPreparing: Bool { progress != nil }

    /// This encoder was prepared on this Mac once, so a later update prepares it again in the background
    /// instead of sending the window back to the setup guide.
    var wasPrepared: Bool {
        guard let stamp else {
            return true
        }
        return prepared?.encoder == stamp.encoder
    }

    /// Prepares the encoder when this Mac, this version of Tact and these files need it.
    func prepare() {
        guard progress == nil, let stamp, stamp != prepared else {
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
            onChange?()
        }
    }

    /// What is installed now; nil without an encoder.
    private var stamp: EncoderStamp? {
        let id = settings.modelID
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
