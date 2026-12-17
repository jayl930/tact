import CoreML
import Foundation
import TactEngineKit

/// Loads each Neural Engine model once, which makes macOS compile it for this Mac and keep the result.
/// It doesn't touch the transcription model, so a meeting can be transcribed on the GPU meanwhile.
struct NeuralEncoder: EncoderPreparing {
    func prepare(directory: String, progress: @Sendable (Double) -> Void) throws {
        let folder = URL(fileURLWithPath: directory)
        let parts = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "mlmodelc" }
        guard !parts.isEmpty else {
            throw EngineError.failed("The Neural Engine models are missing.")
        }
        // As transcribe2kr.cpp loads them: macOS prepares a model for these units.
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        progress(0)
        for (number, part) in parts.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                _ = try MLModel(contentsOf: part, configuration: configuration)
            }
            progress(Double(number + 1) / Double(parts.count))
        }
    }
}
