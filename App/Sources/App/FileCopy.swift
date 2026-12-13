import AVFoundation
import Foundation
import TactEngineKit

/// Copies audio off the main thread (a long WAV can be gigabytes) and returns its length in seconds.
enum FileCopy {
    static func copy(_ source: URL, to target: URL) async throws -> Double {
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.copyItem(at: source, to: target)
            return AVAudioFile.duration(of: target)
        }.value
    }
}
