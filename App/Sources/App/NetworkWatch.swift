import Foundation
import Network

/// Whether this Mac has a way to the network, and when it gets one again. macOS tells both by itself.
@MainActor
final class NetworkWatch {
    /// The Mac has a way to the network again, or macOS said for the first time that it has one.
    var onReturn: (() -> Void)?
    /// False until macOS has told, which it does right after `start`.
    private(set) var isOnline = false
    private let monitor = NWPathMonitor()

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            // A way that opens once it is used, as some VPNs do, counts as one.
            let isOnline = path.status != .unsatisfied
            MainActor.assumeIsolated { self?.update(isOnline) }
        }
        monitor.start(queue: .main)
    }

    private func update(_ isOnline: Bool) {
        let isBack = isOnline && !self.isOnline
        self.isOnline = isOnline
        if isBack {
            onReturn?()
        }
    }
}
