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
/// `TypingEngineClient` has one of its own for dictations.
public final class LiveEngineClient: LiveEngine {
    /// Everything said in a dictation, or why it can't be had.
    typealias Said = Result<[LiveLine], EngineError>

    private struct Session {
        var id: String
        var connection: NSXPCConnection
        var onEvent: @Sendable (LiveEvent) -> Void
        /// Who waits for `finish`.
        var onSaid: (@Sendable (Said) -> Void)?
    }

    private struct State {
        var session: Session?
        /// Why the last session is over, for a `finish` that comes after that.
        var ending = EngineError.cancelled
        /// When the helper last went away during a session.
        var lostAt: Date?
    }

    /// Unchecked for the connection, which any thread may use.
    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())
    private let connect: @Sendable () -> NSXPCConnection
    private let now: @Sendable () -> Date
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "LiveEngineClient")

    public convenience init() {
        self.init { NSXPCConnection(serviceName: EngineService.name) }
    }

    /// `connect`: a new connection to the helper. Tests give one of their own.
    init(
        connect: @escaping @Sendable () -> NSXPCConnection,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.connect = connect
        self.now = now
    }

    /// A session is running, so the helper is needed.
    public var isRunning: Bool { state.withLockUnchecked { $0.session != nil } }

    /// Whether a session can be why the helper crashed just now: it was running in it then.
    public var explainsCrash: Bool {
        let now = now()
        return state.withLockUnchecked { state in
            if state.session != nil {
                return true
            }
            // Each connection to the helper hears of a crash by itself, at about the same time and in any order.
            guard let lostAt = state.lostAt else {
                return false
            }
            return now.timeIntervalSince(lostAt) < 5
        }
    }

    public func start(_ job: LiveJob, onEvent: @escaping @Sendable (LiveEvent) -> Void) {
        end()
        guard let data = try? EngineCoding.encode(job) else {
            let reason = "The live text job couldn't be written."
            state.withLockUnchecked { $0.ending = .failed(reason) }
            onEvent(.failed(reason))
            return
        }
        let id = job.id.uuidString
        let connection = makeConnection(id)
        state.withLockUnchecked { $0 = State(session: Session(id: id, connection: connection, onEvent: onEvent)) }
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

    /// Ends a dictation and gives everything said in it, once the last of it is transcribed. `done` is called
    /// once whatever happens: also when the helper goes away, or `end` comes first.
    func finish(_ done: @escaping @Sendable (Said) -> Void) {
        let (session, ending) = state.withLockUnchecked { state -> (Session?, EngineError) in
            // One can wait for a session, no more.
            guard let session = state.session, session.onSaid == nil else {
                return (nil, state.ending)
            }
            state.session?.onSaid = done
            return (session, state.ending)
        }
        guard let session else {
            done(.failure(ending))
            return
        }
        let id = session.id
        // Both hold on to the client: without it nobody would tell `done`.
        guard let proxy = session.connection.remoteObjectProxyWithErrorHandler({ _ in
            self.lost(id)
        }) as? any EngineServiceProtocol else {
            lost(id)
            return
        }
        proxy.finishLive(sessionID: id) { data, message in
            let lines = data.flatMap { try? EngineCoding.decode([LiveLine].self, from: $0) }
            let said = lines.map { Said.success($0) } ?? .failure(EngineError(reply: message))
            self.take(id, said)?.connection.invalidate()
        }
    }

    public func end() {
        guard let ended = take(nil, .failure(.cancelled)) else {
            return
        }
        (ended.connection.remoteObjectProxy as? any EngineServiceProtocol)?.endLive(sessionID: ended.id)
        // Lets the message above go out first.
        ended.connection.scheduleSendBarrierBlock { [connection = ended.connection] in
            connection.invalidate()
        }
    }

    private var current: (id: String, connection: NSXPCConnection)? {
        state.withLockUnchecked { $0.session.map { ($0.id, $0.connection) } }
    }

    /// Takes the session away, so nothing more is sent to it or heard from it. `id`: only if it is this one.
    /// Every session is over by this, and only once, so here whoever waits for `finish` gets their answer.
    private func take(_ id: String?, _ said: Said) -> Session? {
        let now = now()
        let taken = state.withLockUnchecked { state -> Session? in
            guard let running = state.session, id == nil || running.id == id else {
                return nil
            }
            state.session = nil
            if case .failure(let error) = said {
                state.ending = error
                if error == .crashed {
                    state.lostAt = now
                }
            }
            return running
        }
        taken?.onSaid?(said)
        return taken
    }

    fileprivate func report(_ event: LiveEvent, sessionID: String) {
        if case .failed(let reason) = event {
            guard let ended = take(sessionID, .failure(.failed(reason))) else {
                return
            }
            ended.onEvent(event)
            ended.connection.invalidate()
            return
        }
        let handler = state.withLockUnchecked { $0.session?.id == sessionID ? $0.session?.onEvent : nil }
        handler?(event)
    }

    /// The helper crashed or went away.
    private func lost(_ id: String) {
        guard let ended = take(id, .failure(.crashed)) else {
            return
        }
        logger.error("Engine helper went away during live text")
        ended.onEvent(.crashed)
        ended.connection.invalidate()
    }

    private func makeConnection(_ id: String) -> NSXPCConnection {
        let connection = connect()
        connection.remoteObjectInterface = NSXPCInterface(with: (any EngineServiceProtocol).self)
        connection.exportedInterface = NSXPCInterface(with: (any EngineProgressReceiver).self)
        connection.exportedObject = LiveSink(client: self)
        connection.interruptionHandler = { [weak self] in self?.lost(id) }
        connection.invalidationHandler = { [weak self] in self?.lost(id) }
        return connection
    }
}

extension LiveJob {
    /// The id of a job that can't be read as a whole, because it comes from another version of Tact: enough to
    /// tell its sender.
    public static func id(in data: Data) -> UUID? {
        struct Named: Decodable {
            var id: UUID
        }
        return try? EngineCoding.decode(Named.self, from: data).id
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
