import Foundation
import Synchronization
import Testing
@testable import TactEngineKit

/// Stands in for the helper, in this process: the connection and its messages are real, the model isn't.
private final class FakeHelper: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    /// What comes of `finishLive`.
    enum Answer: Sendable {
        case said([LiveLine])
        case error(String)
        /// It is still at it.
        case nothing
        case crash
        /// The session ends by itself while the app waits, or before it asks.
        case failure(String, atOnce: Bool)
    }

    struct Seen: Sendable {
        var jobs: [LiveJob] = []
        /// Where each stretch of audio began.
        var heard: [Double] = []
        var finished = 0
        var ended = 0
    }

    let listener = NSXPCListener.anonymous()
    let answer: Mutex<Answer>
    let log = Mutex(Seen())
    var seen: Seen { log.withLock { $0 } }

    init(_ answer: Answer) {
        self.answer = Mutex(answer)
        super.init()
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: (any EngineServiceProtocol).self)
        connection.remoteObjectInterface = NSXPCInterface(with: (any EngineProgressReceiver).self)
        connection.exportedObject = FakeService(self, connection)
        connection.resume()
        return true
    }
}

private final class FakeService: NSObject, EngineServiceProtocol, @unchecked Sendable {
    private let helper: FakeHelper
    private weak var connection: NSXPCConnection?
    /// Kept, because letting go of a reply is an answer too.
    private let unanswered = Mutex<[@Sendable (Data?, String?) -> Void]>([])

    init(_ helper: FakeHelper, _ connection: NSXPCConnection) {
        self.helper = helper
        self.connection = connection
    }

    func run(_ job: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {}
    func cancel(jobID: String) {}
    func flushLive(track: String, sessionID: String) {}

    func startLive(_ job: Data) {
        guard let job = try? EngineCoding.decode(LiveJob.self, from: job) else {
            return
        }
        helper.log.withLock { $0.jobs.append(job) }
        if case .failure(let reason, atOnce: true) = helper.answer.withLock({ $0 }) {
            tell(.failed(reason), job.id.uuidString)
        }
    }

    func liveAudio(_ samples: Data, track: String, start: Double, sessionID: String, reply: @escaping @Sendable () -> Void) {
        helper.log.withLock { $0.heard.append(start) }
        reply()
    }

    func finishLive(sessionID: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
        helper.log.withLock { $0.finished += 1 }
        switch helper.answer.withLock({ $0 }) {
        case .said(let lines):
            reply(try? EngineCoding.encode(lines), nil)
        case .error(let message):
            reply(nil, message)
        case .nothing:
            unanswered.withLock { $0.append(reply) }
        case .crash:
            unanswered.withLock { $0.append(reply) }
            connection?.invalidate()
        case .failure(let reason, _):
            unanswered.withLock { $0.append(reply) }
            tell(.failed(reason), sessionID)
        }
    }

    func endLive(sessionID: String) {
        helper.log.withLock { $0.ended += 1 }
    }

    private func tell(_ event: LiveEvent, _ sessionID: String) {
        guard let data = try? EngineCoding.encode(event) else {
            return
        }
        (connection?.remoteObjectProxy as? any EngineProgressReceiver)?.live(data, sessionID: sessionID)
    }
}

@Suite(.timeLimit(.minutes(1))) struct TypingEngineTests {
    private let job = LiveJob(language: "ko", modelDirectory: "/m", purpose: .typing)
    private let lines = [
        LiveLine(track: .mic, start: 0.5, end: 2, text: "안녕하세요."),
        LiveLine(track: .mic, start: 3, end: 5, text: "반갑습니다.", wordStarts: [3]),
    ]

    private func client(_ helper: FakeHelper) -> TypingEngineClient {
        TypingEngineClient { NSXPCConnection(listenerEndpoint: helper.listener.endpoint) }
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }

    @Test func finishingGivesEverythingSaid() async throws {
        let helper = FakeHelper(.said(lines))
        let client = client(helper)
        client.start(job)
        #expect(client.isRunning)
        client.send([0, 0.5], start: 0)
        client.send([0.5, 0], start: 0.1)
        let said = try await client.finish()
        #expect(said == lines)
        #expect(!client.isRunning)
        // All of the audio was there before the end of it.
        #expect(helper.seen.heard == [0, 0.1])
        #expect(helper.seen.jobs.map(\.purpose) == [.typing])
    }

    @Test func theNextDictationIsAnotherSession() async throws {
        let helper = FakeHelper(.said(lines))
        let client = client(helper)
        client.start(job)
        _ = try await client.finish()
        helper.answer.withLock { $0 = .said([]) }
        client.start(job)
        // The end of the first one isn't taken for the end of this one.
        #expect(client.isRunning)
        let said = try await client.finish()
        #expect(said.isEmpty)
        let ids = helper.seen.jobs.map(\.id)
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
    }

    @Test func anErrorOfTheHelperIsThrown() async {
        let client = client(FakeHelper(.error("no model")))
        client.start(job)
        await #expect(throws: EngineError.failed("no model")) {
            try await client.finish()
        }
        #expect(!client.isRunning)
    }

    @Test func aHelperThatCrashesMeanwhileEndsTheWait() async {
        let client = client(FakeHelper(.crash))
        client.start(job)
        await #expect(throws: EngineError.crashed) {
            try await client.finish()
        }
        #expect(!client.isRunning)
    }

    @Test func aHelperThatCannotBeReachedEndsTheWait() async {
        let client = TypingEngineClient { NSXPCConnection(serviceName: "Kryptic.Tact.NoSuchHelper") }
        client.start(job)
        await #expect(throws: EngineError.crashed) {
            try await client.finish()
        }
    }

    @Test(arguments: [true, false]) func aSessionThatEndedByItselfSaysWhy(before: Bool) async {
        let client = client(FakeHelper(.failure("broken", atOnce: before)))
        client.start(job)
        if before {
            await until { !client.isRunning }
        }
        await #expect(throws: EngineError.failed("broken")) {
            try await client.finish()
        }
        #expect(!client.isRunning)
    }

    @Test func cancellingEndsTheWait() async {
        let helper = FakeHelper(.nothing)
        let client = client(helper)
        client.start(job)
        let waiting = Task { try await client.finish() }
        await until { helper.seen.finished == 1 }
        #expect(client.isRunning)
        // Someone else can't take the answer away from who waits for it.
        await #expect(throws: EngineError.cancelled) {
            try await client.finish()
        }
        client.cancel()
        await #expect(throws: EngineError.cancelled) {
            try await waiting.value
        }
        #expect(!client.isRunning)
        // The helper stops too.
        await until { helper.seen.ended == 1 }
    }

    @Test func withoutADictationThereIsNothingToWaitFor() async {
        let client = client(FakeHelper(.nothing))
        await #expect(throws: EngineError.cancelled) {
            try await client.finish()
        }
        client.start(job)
        client.cancel()
        await #expect(throws: EngineError.cancelled) {
            try await client.finish()
        }
    }

    /// So its sender can be told that it can't be read.
    @Test func aJobThatCannotBeReadStillHasItsID() throws {
        let id = UUID()
        let other = Data("{\"id\":\"\(id.uuidString)\",\"tongue\":\"ko\"}".utf8)
        #expect(throws: DecodingError.self) {
            try EngineCoding.decode(LiveJob.self, from: other)
        }
        #expect(LiveJob.id(in: other) == id)
        let whole = try EngineCoding.encode(job)
        #expect(LiveJob.id(in: whole) == job.id)
        #expect(LiveJob.id(in: Data("{}".utf8)) == nil)
    }

    @Test func aJobThatDoesntSayWhatItIsForMakesCaptions() throws {
        let old = """
        {"id":"\(UUID().uuidString)","language":"ko","modelDirectory":"/m","hotwords":[]}
        """
        #expect(try EngineCoding.decode(LiveJob.self, from: Data(old.utf8)).purpose == .captions)
        #expect(LiveJob(language: "ko", modelDirectory: "/m").purpose == .captions)
        #expect(try EngineCoding.decode(LiveJob.self, from: EngineCoding.encode(job)) == job)
    }
}
