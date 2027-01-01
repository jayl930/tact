import Foundation
import Synchronization
import TactEngineKit

/// One download into a file that may hold its start already, reporting as it goes.
final class FileDownload: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, any Error>?
        var handle: FileHandle?
        var received: Int64 = 0
        var total: Int64 = 0
        var failure: (any Error)?
        var lastReport: ContinuousClock.Instant?
    }

    private let state = Mutex(State())
    private let file: URL
    private let have: Int64
    private let progress: @Sendable (_ received: Int64, _ total: Int64) -> Void

    init(file: URL, have: Int64, progress: @escaping @Sendable (_ received: Int64, _ total: Int64) -> Void) {
        self.file = file
        self.have = have
        self.progress = progress
    }

    func run(_ task: URLSessionDataTask) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.withLock { $0.continuation = continuation }
                task.delegate = self
                task.resume()
                if Task.isCancelled {
                    task.cancel()
                }
            }
        } onCancel: {
            // Cancelled before it was resumed, it would end without a word to its delegate.
            if task.state != .suspended {
                task.cancel()
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let expected = max(response.expectedContentLength, 0)
        do {
            switch status {
            case 206:
                // The rest of the file, after what is in it.
                let handle = try FileHandle(forWritingTo: file)
                try handle.seekToEnd()
                state.withLock { $0.handle = handle; $0.received = have; $0.total = have + expected }
            case 200:
                // The whole file: the server ignored the range, or there was nothing yet.
                let handle = try FileHandle(forWritingTo: file)
                try handle.truncate(atOffset: 0)
                state.withLock { $0.handle = handle; $0.received = 0; $0.total = expected }
            case 416:
                // Asked for bytes past the end: the file is all there. The checksum decides.
                return .cancel
            default:
                throw EngineError.failed("The server refused the download.")
            }
        } catch {
            state.withLock { $0.failure = error }
            return .cancel
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let now = ContinuousClock.now
        let report: (Int64, Int64)? = state.withLock { state in
            guard let handle = state.handle, state.failure == nil else {
                return nil
            }
            do {
                try handle.write(contentsOf: data)
            } catch {
                state.failure = error
                dataTask.cancel()
                return nil
            }
            state.received += Int64(data.count)
            // Data comes every few kilobytes; ten updates a second are plenty for the bar.
            guard state.lastReport.map({ now - $0 >= .milliseconds(100) }) ?? true || state.received == state.total else {
                return nil
            }
            state.lastReport = now
            return state.total > 0 ? (state.received, state.total) : nil
        }
        if let report {
            progress(report.0, report.1)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let state = state.withLock { state in
            try? state.handle?.close()
            state.handle = nil
            return state
        }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        if let failure = state.failure {
            state.continuation?.resume(throwing: failure)
        } else if status == 416 {
            state.continuation?.resume()
        } else if let error {
            state.continuation?.resume(throwing: error)
        } else {
            state.continuation?.resume()
        }
    }
}
