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
    /// What it tells of a session as soon as that begins.
    let events: [LiveEvent]
    let log = Mutex(Seen())
    var seen: Seen { log.withLock { $0 } }

    init(_ answer: Answer, tells events: [LiveEvent] = []) {
        self.answer = Mutex(answer)
        self.events = events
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
        helper.events.forEach { tell($0, job.id.uuidString) }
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

/// All that was told of a dictation.
private final class Told: Sendable {
    private let state = Mutex<[TypingEvent]>([])
    var events: [TypingEvent] { state.withLock { $0 } }

    func add(_ event: TypingEvent) {
        state.withLock { $0.append(event) }
    }
}

@Suite(.timeLimit(.minutes(1))) struct TypingEngineTests {
    private let job = LiveJob(language: "ko", modelDirectory: "/m", purpose: .typing)
    private let lines: [LiveLine] = [
        LiveLine(track: .mic, start: 0.5, end: 2, text: "안녕하세요."),
        LiveLine(track: .mic, start: 3, end: 5, text: "반갑습니다.", wordStarts: [3]),
    ]

    private func client(_ helper: FakeHelper) -> TypingEngineClient {
        TypingEngineClient { NSXPCConnection(listenerEndpoint: helper.listener.endpoint) }
    }

    /// The same once more, as a session of its own.
    private func another() -> LiveJob {
        var next = job
        next.id = UUID()
        return next
    }

    /// For as long as it takes: the time limit of the suite ends it.
    private func until(_ condition: () -> Bool) async {
        while !condition(), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }

    @Test func finishingGivesEverythingSaid() async throws {
        let helper = FakeHelper(.said(lines))
        let client = client(helper)
        client.start(job) { _ in }
        #expect(client.isRunning)
        let (first, second): ([Float], [Float]) = ([0, 0.5], [0.5, 0])
        client.send(first, start: 0)
        client.send(second, start: 0.1)
        let said = try await client.finish(job.id)
        #expect(said == lines)
        #expect(!client.isRunning)
        // All of the audio was there before the end of it.
        let seen = helper.seen
        let starts: [Double] = [0, 0.1]
        #expect(seen.heard == starts)
        #expect(seen.jobs.count == 1)
        #expect(seen.jobs.first?.purpose == .typing)
    }

    @Test func theNextDictationIsAnotherSession() async throws {
        let helper = FakeHelper(.said(lines))
        let client = client(helper)
        client.start(job) { _ in }
        _ = try await client.finish(job.id)
        helper.answer.withLock { $0 = FakeHelper.Answer.said([]) }
        let next = another()
        client.start(next) { _ in }
        // The end of the first one isn't taken for the end of this one.
        #expect(client.isRunning)
        let said = try await client.finish(next.id)
        #expect(said.isEmpty)
        let ids: [UUID] = helper.seen.jobs.map(\.id)
        let started: [UUID] = [job.id, next.id]
        #expect(ids == started)
    }

    /// Cancelled just as its text was asked for, and somebody speaks again: that one isn't ended by it.
    @Test func askingLateForADictationLeavesTheNextOneAlone() async throws {
        let helper = FakeHelper(.said(lines))
        let client = client(helper)
        client.start(job) { _ in }
        client.cancel()
        let next = another()
        client.start(next) { _ in }
        await #expect(throws: EngineError.cancelled) {
            try await client.finish(job.id)
        }
        #expect(client.isRunning)
        let said = try await client.finish(next.id)
        #expect(said == lines)
        #expect(helper.seen.finished == 1)
    }

    @Test func anErrorOfTheHelperIsThrown() async {
        let client = client(FakeHelper(.error("no model")))
        client.start(job) { _ in }
        await #expect(throws: EngineError.failed("no model")) {
            try await client.finish(job.id)
        }
        #expect(!client.isRunning)
    }

    @Test func aHelperThatCrashesMeanwhileEndsTheWait() async {
        let client = client(FakeHelper(.crash))
        client.start(job) { _ in }
        await #expect(throws: EngineError.crashed) {
            try await client.finish(job.id)
        }
        #expect(!client.isRunning)
    }

    @Test func aHelperThatCannotBeReachedEndsTheWait() async {
        let client = TypingEngineClient { NSXPCConnection(serviceName: "Kryptic.Tact.NoSuchHelper") }
        client.start(job) { _ in }
        await #expect(throws: EngineError.crashed) {
            try await client.finish(job.id)
        }
    }

    @Test(arguments: [true, false] as [Bool]) func aSessionThatEndedByItselfSaysWhy(before: Bool) async {
        let client = client(FakeHelper(.failure("broken", atOnce: before)))
        client.start(job) { _ in }
        if before {
            await until { !client.isRunning }
        }
        await #expect(throws: EngineError.failed("broken")) {
            try await client.finish(job.id)
        }
        #expect(!client.isRunning)
    }

    /// The rest is for captions.
    @Test func tellsWhetherSomebodyTalksAndNothingElse() async throws {
        let line = LiveLine(track: .mic, start: 0, end: 1, text: "안녕하세요.")
        let events: [LiveEvent] = [.ready, .speaking(.mic, true), .line(line), .speaking(.mic, false)]
        let client = client(FakeHelper(.said(lines), tells: events))
        let told = Told()
        client.start(job) { told.add($0) }
        await until { told.events.count == 2 }
        _ = try await client.finish(job.id)
        // What `finish` gives isn't told as an end.
        let speaking: [TypingEvent] = [.speaking(true), .speaking(false)]
        #expect(told.events == speaking)
    }

    @Test func tellsThatTheSessionFailed() async {
        let client = client(FakeHelper(.failure("broken", atOnce: true)))
        let told = Told()
        client.start(job) { told.add($0) }
        await until { !told.events.isEmpty }
        let failed: [TypingEvent] = [.ended(EngineError.failed("broken"))]
        #expect(told.events == failed)
    }

    /// Whoever waits for the text and whoever listens both hear of it, once each.
    @Test func tellsThatTheHelperWentAway() async {
        let client = client(FakeHelper(.crash))
        let told = Told()
        client.start(job) { told.add($0) }
        await #expect(throws: EngineError.crashed) {
            try await client.finish(job.id)
        }
        await until { !told.events.isEmpty }
        let crashed: [TypingEvent] = [.ended(EngineError.crashed)]
        #expect(told.events == crashed)
    }

    @Test func cancellingTellsNothing() async {
        let helper = FakeHelper(.nothing)
        let client = client(helper)
        let told = Told()
        client.start(job) { told.add($0) }
        await until { !helper.seen.jobs.isEmpty }
        client.cancel()
        await until { helper.seen.ended == 1 }
        #expect(told.events.isEmpty)
    }

    @Test func cancellingEndsTheWait() async {
        let helper = FakeHelper(.nothing)
        let client = client(helper)
        client.start(job) { _ in }
        let waiting = Task { try await client.finish(job.id) }
        await until { helper.seen.finished == 1 }
        #expect(client.isRunning)
        // Someone else can't take the answer away from who waits for it.
        await #expect(throws: EngineError.cancelled) {
            try await client.finish(job.id)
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
            try await client.finish(job.id)
        }
        client.start(job) { _ in }
        client.cancel()
        await #expect(throws: EngineError.cancelled) {
            try await client.finish(job.id)
        }
    }

    /// So its sender can be told that it can't be read.
    @Test func aJobThatCannotBeReadStillHasItsID() throws {
        let id = UUID()
        let text = "{\"id\":\"\(id.uuidString)\",\"tongue\":\"ko\"}"
        let other = Data(text.utf8)
        #expect(throws: DecodingError.self) {
            try EngineCoding.decode(LiveJob.self, from: other)
        }
        #expect(LiveJob.id(in: other) == id)
        let whole = try EngineCoding.encode(job)
        #expect(LiveJob.id(in: whole) == job.id)
        let nothing = Data("{}".utf8)
        #expect(LiveJob.id(in: nothing) == nil)
    }

    @Test func aJobThatDoesntSayWhatItIsForMakesCaptions() throws {
        let id = UUID().uuidString
        let old = """
        {"id":"\(id)","language":"ko","modelDirectory":"/m","hotwords":[]}
        """
        let read = try EngineCoding.decode(LiveJob.self, from: Data(old.utf8))
        #expect(read.purpose == .captions)
        let made = LiveJob(language: "ko", modelDirectory: "/m")
        #expect(made.purpose == .captions)
        let written = try EngineCoding.encode(job)
        let again = try EngineCoding.decode(LiveJob.self, from: written)
        #expect(again == job)
    }
}
