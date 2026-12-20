import CoreML
import Foundation
import Synchronization
import TactEngineKit

/// Loads each Neural Engine model once, which makes macOS compile it for this Mac and keep the result.
/// It doesn't touch the transcription model, so a meeting can be transcribed on the GPU meanwhile.
struct NeuralEncoder: EncoderPreparing {
    func prepare(directory: String, progress: @escaping @Sendable (Double) -> Void) throws {
        let folder = URL(fileURLWithPath: directory)
        let parts = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "mlmodelc" }
            .map { (url: $0, bytes: max(Self.size(of: $0), 1)) }
        guard !parts.isEmpty else {
            throw EngineError.failed("The Neural Engine models are missing.")
        }
        // As transcribe2kr.cpp loads them: macOS prepares a model for these units.
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        // Each part counts by its size, and the bar creeps on while macOS works on one, so it never sits
        // still for seconds and then leaps.
        let all = Double(parts.reduce(0) { $0 + $1.bytes })
        var done = 0.0
        var speed: Double?
        progress(0)
        for part in parts {
            try Task.checkCancellation()
            let share = Double(part.bytes) / all
            let expected = max(1.5, Double(part.bytes) / (speed ?? 120_000_000))
            let started = Date()
            let base = done
            let creep = Creep { elapsed in
                // Closes in on 90 % of the part's share and slows down, so a slow part never fills it.
                progress(base + share * 0.9 * (1 - exp(-elapsed / expected)))
            }
            defer { creep.stop() }
            try autoreleasepool {
                _ = try MLModel(contentsOf: part.url, configuration: configuration)
            }
            creep.stop()
            let seconds = max(Date().timeIntervalSince(started), 0.05)
            speed = Double(part.bytes) / seconds
            done += share
            progress(min(done, 1))
        }
    }

    private static func size(of folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

/// Calls `tick` with the seconds since it began, ten times a second, on its own thread until stopped.
/// `stop` returns once the last tick is over, so nothing reports after the step that follows it.
private final class Creep: Sendable {
    private let stopped = Mutex(false)
    private let finished = DispatchSemaphore(value: 0)

    init(_ tick: @escaping @Sendable (TimeInterval) -> Void) {
        let started = Date()
        // Mutex can't be copied into the closure; the thread holds the object until it ends.
        let thread = Thread { [self] in
            while true {
                Thread.sleep(forTimeInterval: 0.1)
                // Held while ticking, so `stop` can't slip in between the check and the tick.
                let over = self.stopped.withLock { stopped -> Bool in
                    if !stopped {
                        tick(Date().timeIntervalSince(started))
                    }
                    return stopped
                }
                if over {
                    break
                }
            }
            self.finished.signal()
        }
        thread.start()
    }

    /// Safe to call more than once.
    func stop() {
        let first = stopped.withLock { stopped -> Bool in
            defer { stopped = true }
            return !stopped
        }
        if first {
            finished.wait()
        }
    }
}
