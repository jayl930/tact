import Foundation

extension URL {
    /// What is free on the disk this is on, with what macOS clears when it is needed. It says zero for that on
    /// some disks, so the plain free space counts too. Nil when nothing is there.
    var freeSpace: Int64? {
        // A URL keeps the values it has read.
        var url = self
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return [values?.volumeAvailableCapacityForImportantUsage, values?.volumeAvailableCapacity.map(Int64.init)]
            .compactMap(\.self).max()
    }
}
