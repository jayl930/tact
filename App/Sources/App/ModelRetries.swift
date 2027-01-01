import Foundation
import TactCore

extension ModelStore {
    /// `fetch`, which goes on by itself after the connection was lost for a while. What arrived stays in `file`.
    nonisolated static func fetchThroughLosses(
        _ url: URL,
        to file: URL,
        progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void
    ) async throws -> URL {
        var retry = DownloadRetry()
        while true {
            do {
                return try await fetch(url, to: file, progress: progress)
            } catch {
                let received = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
                guard let seconds = retry.wait(after: error, received: received) else {
                    throw error
                }
                try await Task.sleep(for: .seconds(seconds))
            }
        }
    }
}
