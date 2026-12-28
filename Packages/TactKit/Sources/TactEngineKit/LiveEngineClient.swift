import Foundation
import os

/// What live text depends on. Tests inject a fake.
public protocol LiveEngine: Sendable {
    /// Begins a session, in place of one that is running. `onEvent` is called in order, from any thread,
    /// and no more once the session has ended.
    func start(_ job: LiveJob, onEvent: @escaping @Sendable (LiveEvent) -> Void)
    /// `done` is called once, when the audio is taken in or lost. Without a session it is lost.
    func send(_ audio: LiveAudio, done: @escaping @Sendable () -> Void)
    /// The recording is paused: ends what is being said on this track.
    func flush(_ track: TrackKind)
    func end()
}

/// Live text through the XPC helper, on a connection of its own: nothing that goes wrong here reaches the
/// transcription jobs of `EngineClient`, unless the helper itself goes down.
public final class LiveEngineClient: LiveEngine {
    private struct Session {
        var id: String
        var connection: NSXPCConnection
        var onEvent: @Sendable (LiveEvent) -> Void
    }

    /// Unchecked for the connection, which any thread may use.
    private let session = OSAllocatedUnfairLock<Session?>(uncheckedState: nil)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "LiveEngineClient")

    public init() {}

    /// A session is running, so the helper is needed.
    public var isRunning: Bool { session.withLockUnchecked { $0 != nil } }

    public func start(_ job: LiveJob, onEvent: @escaping @Sendable (LiveEvent) -> Void) {
        end()
        guard let data = try? EngineCoding.encode(job) else {
            onEvent(.failed("The live text job couldn't be written."))
            return
        }
        let id = job.id.uuidString
        let connection = makeConnection(id)
        session.withLockUnchecked { $0 = Session(id: id, connection: connection, onEvent: onEvent) }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
            self?.lost(id)
        } as? any EngineServiceProtocol
        proxy?.startLive(data)
    }

    public func send(_ audio: LiveAudio, done: @escaping @Sendable () -> Void) {
        guard let (id, connection) = current else {
            done()
            return
        }
        // Either the reply or the error handler is called, once.
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ [weak self] _ in
            done()
            self?.lost(id)
        }) as? any EngineServiceProtocol else {
            done()
            return
        }
        proxy.liveAudio(audio.data, track: audio.track.rawValue, start: audio.start, sessionID: id, reply: done)
    }

    public func flush(_ track: TrackKind) {
        guard let (id, connection) = current else {
            return
        }
        (connection.remoteObjectProxy as? any EngineServiceProtocol)?.flushLive(track: track.rawValue, sessionID: id)
    }

    public func end() {
        guard let ended = take(nil) else {
            return
        }
        (ended.connection.remoteObjectProxy as? any EngineServiceProtocol)?.endLive(sessionID: ended.id)
        // Lets the message above go out first.
        ended.connection.scheduleSendBarrierBlock { [connection = ended.connection] in
            connection.invalidate()
        }
    }

    private var current: (id: String, connection: NSXPCConnection)? {
        session.withLockUnchecked { $0.map { ($0.id, $0.connection) } }
    }

    /// Takes the session away, so nothing more is sent to it or heard from it. `id`: only if it is this one.
    private func take(_ id: String?) -> Session? {
        session.withLockUnchecked { session in
            guard let running = session, id == nil || running.id == id else {
                return nil
            }
            session = nil
            return running
        }
    }

    fileprivate func report(_ event: LiveEvent, sessionID: String) {
        if case .failed = event {
            guard let ended = take(sessionID) else {
                return
            }
            ended.onEvent(event)
            ended.connection.invalidate()
            return
        }
        let handler = session.withLockUnchecked { $0?.id == sessionID ? $0?.onEvent : nil }
        handler?(event)
    }

    /// The helper crashed or went away.
    private func lost(_ id: String) {
        guard let ended = take(id) else {
            return
        }
        logger.error("Engine helper went away during live text")
        ended.onEvent(.crashed)
        ended.connection.invalidate()
    }

    private func makeConnection(_ id: String) -> NSXPCConnection {
        let connection = NSXPCConnection(serviceName: EngineService.name)
        connection.remoteObjectInterface = NSXPCInterface(with: (any EngineServiceProtocol).self)
        connection.exportedInterface = NSXPCInterface(with: (any EngineProgressReceiver).self)
        connection.exportedObject = LiveSink(client: self)
        connection.interruptionHandler = { [weak self] in self?.lost(id) }
        connection.invalidationHandler = { [weak self] in self?.lost(id) }
        return connection
    }
}

private final class LiveSink: NSObject, EngineProgressReceiver, @unchecked Sendable {
    private weak var client: LiveEngineClient?

    init(client: LiveEngineClient) {
        self.client = client
    }

    func progress(jobID: String, stage: String, fraction: Double) {}

    func live(_ event: Data, sessionID: String) {
        guard let event = try? EngineCoding.decode(LiveEvent.self, from: event) else {
            return
        }
        client?.report(event, sessionID: sessionID)
    }
}
