import Foundation

/// When a download goes on by itself after the connection was lost: soon at first, then after longer waits,
/// until it is given up after about two minutes. Bytes that came since show that the connection was back, so
/// the next loss starts over.
public struct DownloadRetry: Sendable {
    /// Seconds before each further try.
    private static let waits: [Double] = [2, 5, 15, 30, 60]

    private var tries = 0
    private var received: Int64 = 0

    public init() {}

    /// Seconds to wait before going on after `error`, or nil to give up. `received` counts all bytes that are
    /// there so far.
    public mutating func wait(after error: any Error, received: Int64) -> Double? {
        if received > self.received {
            tries = 0
        }
        self.received = received
        guard Self.isLoss(error), tries < Self.waits.count else {
            return nil
        }
        defer { tries += 1 }
        return Self.waits[tries]
    }

    /// The connection was lost, or there was none. All else another try doesn't change: a full disk, a damaged
    /// file, a server that refuses.
    private static func isLoss(_ error: any Error) -> Bool {
        guard let error = error as? URLError else {
            return false
        }
        return switch error.code {
        case .networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: true
        // How it ends when the connection goes while it is being made secure.
        case .secureConnectionFailed: true
        default: false
        }
    }
}
