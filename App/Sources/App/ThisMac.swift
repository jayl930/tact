import Foundation
import IOKit

/// The Mac Tact runs on, as the setup shows it. Read once: none of it changes while Tact is open.
struct ThisMac: Sendable {
    static let current = ThisMac()

    /// "MacBook Air"
    let name: String
    /// "Apple M4"
    let chip: String
    /// In whole gigabytes, as Apple sells it.
    let memory: Int

    var isLaptop: Bool { name.hasPrefix("MacBook") }

    private init() {
        name = Self.productName ?? "Mac"
        chip = Self.chipName ?? "Apple silicon"
        memory = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
    }

    /// The device tree says "MacBook Air (13-inch, M4, 2025)"; the size and year are left out.
    private static var productName: String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else {
            return nil
        }
        defer { IOObjectRelease(entry) }
        let property = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, nil, 0)
        guard let data = property?.takeRetainedValue() as? Data else {
            return nil
        }
        return text(data)?.components(separatedBy: " (").first
    }

    private static var chipName: String? {
        let key = "machdep.cpu.brand_string"
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else {
            return nil
        }
        return text(bytes)
    }

    /// Both come as C strings: up to the first zero. Nil when nothing is in them.
    private static func text(_ bytes: some Sequence<UInt8>) -> String? {
        let text = String(bytes: bytes.prefix(while: { $0 != 0 }), encoding: .utf8)
        return text?.isEmpty == false ? text : nil
    }
}
