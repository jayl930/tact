import Foundation
import os
import TactEngineKit

/// The XPC helper. Heavy ML runs here so a crash or a big model never takes the app down.
/// It is stateless and quits shortly after its last job so idle memory goes back to zero.
final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: (any EngineServiceProtocol).self)
        connection.remoteObjectInterface = NSXPCInterface(with: (any EngineProgressReceiver).self)
        let service = EngineServiceImpl(connection: connection)
        connection.exportedObject = service
        // Tact went away without ending its live text: the helper must not stay for it.
        connection.invalidationHandler = { [weak service] in service?.endLive() }
        connection.resume()
        return true
    }
}

final class EngineServiceImpl: NSObject, EngineServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [String: Task<Void, Never>] = [:]
    private var live: LiveSession?
    private weak var connection: NSXPCConnection?
    private let logger = Logger(subsystem: "Kryptic.Tact.Engine", category: "Service")

    init(connection: NSXPCConnection) {
        self.connection = connection
    }

    /// Cohere Transcribe 2 (transcribe2kr.cpp) cut at FluidAudio's speaker turns; Silero VAD when
    /// there are no turns. Voice clips and the model install only need the diarizer.
    private static func makePipeline(for job: EngineJob) -> EnginePipeline {
        var transcriber: (any Transcriber)?
        if case .transcribeMeeting(let meeting) = job {
            transcriber = T2Transcriber(
                modelID: meeting.modelID,
                modelPath: URL(fileURLWithPath: meeting.modelDirectory).appendingPathComponent("model.bin").path,
                encoderPath: meeting.encoderDirectory,
                vadPath: Bundle.main.path(forResource: "silero-vad-v6", ofType: "gguf")
            )
        }
        let logger = Logger(subsystem: "Kryptic.Tact.Engine", category: "Diarizer")
        return EnginePipeline(
            transcriber: transcriber,
            diarizer: FluidDiarizer(),
            loader: AudioFileLoader(),
            encoder: NeuralEncoder(),
            onDiarizerError: { error in
                logger.error("Speaker finding failed, one speaker: \(error.localizedDescription, privacy: .public)")
            }
        )
    }

    func run(_ jobData: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {
        let job: EngineJob
        do {
            job = try EngineCoding.decode(EngineJob.self, from: jobData)
        } catch {
            reply(nil, "The transcription engine couldn't read the job: \(error.localizedDescription)")
            return
        }
        IdleExit.shared.jobStarted()
        let receiver = connection?.remoteObjectProxy as? any EngineProgressReceiver
        let jobID = job.id.uuidString
        // Hold the lock until the task is registered, so its own cleanup can't run first.
        lock.lock()
        defer { lock.unlock() }
        tasks[jobID] = Task.detached(priority: .utility) { [logger, weak self] in
            defer {
                self?.lock.withLock { _ = self?.tasks.removeValue(forKey: jobID) }
                IdleExit.shared.jobEnded()
            }
            do {
                let pipeline = Self.makePipeline(for: job)
                let throttle = ProgressThrottle()
                let result = try await pipeline.run(job) { progress in
                    if throttle.shouldSend(progress) {
                        receiver?.progress(jobID: jobID, stage: progress.stage.rawValue, fraction: progress.fraction)
                    }
                }
                reply(try EngineCoding.encode(result), nil)
            } catch is CancellationError {
                reply(nil, EngineError.cancelledReply)
            } catch EngineError.unreadableAudio {
                reply(nil, EngineError.unreadableReply)
            } catch {
                logger.error("Job failed: \(error.localizedDescription, privacy: .public)")
                reply(nil, EngineError.reply(to: error))
            }
        }
    }

    func cancel(jobID: String) {
        lock.withLock { tasks[jobID] }?.cancel()
    }

    func startLive(_ data: Data) {
        endLive()
        let receiver = connection?.remoteObjectProxy as? any EngineProgressReceiver
        let job: LiveJob
        do {
            job = try EngineCoding.decode(LiveJob.self, from: data)
        } catch {
            logger.error("Unreadable live text job: \(error.localizedDescription, privacy: .public)")
            // Without a word the app would wait for this session to begin until the recording is over.
            let failure = LiveEvent.failed("The transcription engine couldn't read the job: \(error.localizedDescription)")
            if let id = LiveJob.id(in: data), let event = try? EngineCoding.encode(failure) {
                receiver?.live(event, sessionID: id.uuidString)
            }
            return
        }
        let id = job.id.uuidString
        let session = LiveSession(job, vadPath: Bundle.main.path(forResource: "silero-vad-v6", ofType: "gguf")) { event in
            if let data = try? EngineCoding.encode(event) {
                receiver?.live(data, sessionID: id)
            }
        }
        lock.withLock { live = session }
    }

    func liveAudio(_ samples: Data, track: String, start: Double, sessionID: String, reply: @escaping @Sendable () -> Void) {
        guard let session = session(sessionID), let track = TrackKind(rawValue: track) else {
            reply()
            return
        }
        session.hear(LiveAudio(track: track, start: start, data: samples), done: reply)
    }

    func flushLive(track: String, sessionID: String) {
        if let track = TrackKind(rawValue: track) {
            session(sessionID)?.flush(track)
        }
    }

    func finishLive(sessionID: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
        guard let session = session(sessionID) else {
            // Its job couldn't be read, or another helper heard it and went away. Not "cancelled", which would
            // let what was said go without a word.
            reply(nil, EngineError.crashed.localizedDescription)
            return
        }
        // Stays the session until then: `endLive` can still stop it.
        session.finish { [weak self] said in
            self?.release(session)
            do {
                reply(try EngineCoding.encode(said.get()), nil)
            } catch EngineError.cancelled {
                reply(nil, EngineError.cancelledReply)
            } catch {
                reply(nil, error.localizedDescription)
            }
        }
    }

    func endLive(sessionID: String) {
        if session(sessionID) != nil {
            endLive()
        }
    }

    func endLive() {
        let ended = lock.withLock {
            defer { live = nil }
            return live
        }
        ended?.end()
    }

    /// It ended by itself. Another may have taken its place.
    private func release(_ session: LiveSession) {
        lock.withLock {
            if live === session {
                live = nil
            }
        }
    }

    private func session(_ id: String) -> LiveSession? {
        lock.withLock { live?.id == id ? live : nil }
    }
}

/// At most ~4 progress messages per second.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast

    func shouldSend(_ progress: EngineProgress) -> Bool {
        lock.withLock {
            let now = Date()
            guard progress.fraction >= 1 || now.timeIntervalSince(last) >= 0.25 else {
                return false
            }
            last = now
            return true
        }
    }
}

/// Exits the helper 30 s after the last job or live session; launchd starts it again on the next message.
final class IdleExit: @unchecked Sendable {
    static let shared = IdleExit()
    private let lock = NSLock()
    private var running = 0
    private var generation = 0

    func jobStarted() {
        lock.withLock {
            running += 1
            generation += 1
        }
    }

    func jobEnded() {
        let current: Int = lock.withLock {
            running -= 1
            generation += 1
            return generation
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [self] in
            // Keeps the lock to the end, so a job that arrives now doesn't begin in a process that is leaving.
            lock.withLock {
                if running == 0 && generation == current {
                    T2Runtime.shared.unload()
                    exit(0)
                }
            }
        }
    }
}

let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
