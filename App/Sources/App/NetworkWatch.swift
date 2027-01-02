import Foundation
import Network

/// Whether this Mac has a way to the network, and when it gets one or another one. macOS tells both by itself.
@MainActor
final class NetworkWatch {
    /// The Mac has a way to the network, and it is new or changed: Wi-Fi is back, or a VPN came up over it.
    var onPath: (() -> Void)?
    /// False until macOS has told, which it does right after `start`.
    private(set) var isOnline = false
    /// How often the Mac lost its way to the network.
    private(set) var losses = 0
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
        if self.isOnline, !isOnline {
            losses += 1
        }
        self.isOnline = isOnline
        if isOnline {
            onPath?()
        }
    }
}
