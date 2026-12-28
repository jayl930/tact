import Foundation
import TactCore

/// The room models take on the disk, looked at before a download starts and again when one fails.
extension ModelStore {
    /// What `model` still takes until it is installed. The encoder's archive and what is unpacked from it are
    /// there side by side for a moment, so both count. A model file is moved into place and counts once.
    func spaceNeeded(for model: ModelInfo) -> Int64 {
        bytesMissing(of: model) + (hasEncoder(model.id) ? 0 : model.encoder?.unpacked ?? 0)
    }

    /// What is still to be downloaded of `model`.
    func bytesMissing(of model: ModelInfo) -> Int64 {
        var missing: Int64 = 0
        if !hasOwnFile(model.id) {
            missing += max(0, model.file.bytes - bytesInPartial(model.file))
        }
        if let encoder = model.encoder, !hasEncoder(model.id) {
            missing += max(0, encoder.bytes - bytesInPartial(encoder))
        }
        return missing
    }

    /// Whether `model` could be installed instead of the others, whose unfinished downloads make room for it.
    func fits(_ model: ModelInfo) -> Bool {
        guard let freeSpace else {
            return true
        }
        let others = ModelCatalog.all.filter { $0.id != model.id && downloading[$0.id] == nil }
        let freed = others.flatMap(\.files).reduce(Int64(0)) { $0 + bytesInPartial($1) }
        return spaceNeeded(for: model) <= freeSpace + freed
    }

    /// Nil when `bytes` fit, or when macOS doesn't say how much is free.
    func lack(of bytes: Int64) -> ModelShortage? {
        guard let freeSpace, freeSpace < bytes else {
            return nil
        }
        return ModelShortage(needed: bytes, free: freeSpace)
    }

    /// With what macOS clears when it is needed. It says zero for that on some disks, so the plain free space counts too.
    private var freeSpace: Int64? {
        let values = try? directory.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return [values?.volumeAvailableCapacityForImportantUsage, values?.volumeAvailableCapacity.map(Int64.init)]
            .compactMap(\.self).max()
    }

    private func bytesInPartial(_ file: ModelFile) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: partial(file).path)[.size] as? Int64) ?? 0
    }
}
