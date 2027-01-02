import Foundation
import Synchronization
import Testing
@testable import TactCore

/// A server that says `start` and then, forever, only that it is there.
private final class PingingServer: Sendable {
    private struct State {
        var sent = 0
        var isOver = false
    }

    private let start: [UInt8]
    private let ping = Array(": ping\n".utf8)
    private let state = Mutex(State())

    init(after start: String) {
        self.start = Array(start.utf8)
    }

    func hangUp() {
        state.withLock { $0.isOver = true }
    }

    var bytes: AsyncStream<UInt8> {
        AsyncStream(unfolding: {
            await Task.yield()
            return self.next()
        })
    }

    private func next() -> UInt8? {
        let sent: Int? = state.withLock { state in
            state.sent += 1
            return state.isOver ? nil : state.sent - 1
        }
        guard let sent else {
            return nil
        }
        return sent < start.count ? start[sent] : ping[(sent - start.count) % ping.count]
    }
}

/// Reading an answer while it is written. The first word of a line says here what the line is.
@Suite(.timeLimit(.minutes(1))) struct AnswerStreamTests {
    /// So long that no test sees the end of it.
    private static let endless: TimeInterval = 36_000

    private func stream(pause: TimeInterval = AnswerStreamTests.endless) -> AnswerStream {
        AnswerStream(pause: pause) { line in
            let words = String(bytes: line, encoding: .utf8) ?? ""
            if words.hasPrefix("text") {
                return .text
            }
            if words.hasPrefix("thought") {
                return .thought
            }
            return words.hasPrefix("end") ? .end : .nothing
        }
    }

    /// What a server sends, one byte after the other.
    private func send(_ text: String, to server: AsyncThrowingStream<UInt8, any Error>.Continuation) {
        for byte in text.utf8 {
            server.yield(byte)
        }
    }

    /// When the silence is over after this whole answer was read, seen from when it would have been over without it.
    private func delay(after answer: String, pause: TimeInterval = AnswerStreamTests.endless) async throws -> Duration {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send(answer, to: server)
        server.finish()
        // Half of it is over already.
        let start = SuspendingClock().now.advanced(by: .seconds(-Self.endless / 2))
        let silence = Silence(Self.endless, from: start)
        _ = try await stream(pause: pause).read(bytes, silence: silence) {}
        let end = try #require(silence.nextEnd())
        return start.advanced(by: .seconds(Self.endless)).duration(to: end)
    }

    @Test func givesTheWholeAnswerAsItCame() async throws {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        let answer = "role\r\n\r\ntext 안녕\n\ntext, and no new line at the end"
        send(answer, to: server)
        server.finish()
        let read = try await stream().read(bytes, silence: Silence(Self.endless)) {}
        #expect(read == Data(answer.utf8))
    }

    /// Some servers, and what is between them and the Mac, don't hang up after an answer.
    @Test func theLastEventEndsItThoughTheConnectionStaysOpen() async throws {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("text\nend\nmore", to: server)
        let read = try await stream().read(bytes, silence: Silence(Self.endless)) {}
        #expect(read == Data("text\nend\n".utf8))
        server.finish()
    }

    @Test func anAnswerThatFallsSilentHalfwayIsGivenUp() async throws {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("role\ntext\n", to: server)
        // Nothing comes any more, and the connection stays open until it is closed here.
        let silent = await #expect(throws: AnswerStream.FellSilent.self) {
            try await stream(pause: 0.01).read(bytes, silence: Silence(Self.endless)) { server.finish() }
        }
        #expect(silent?.isHalfway == true)
    }

    /// A request that is cancelled ends with an error of its own, which says nothing of why.
    @Test func itSaysThatItFellSilentWhateverEndsIt() async {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("text\n", to: server)
        await #expect(throws: AnswerStream.FellSilent.self) {
            try await stream(pause: 0.01).read(bytes, silence: Silence(Self.endless)) { server.finish(throwing: URLError(.cancelled)) }
        }
    }

    /// The gateway before a model that hangs can go on forever saying that it is there.
    @Test func signsOfLifeDontKeepAModelThatNeverBegins() async {
        let server = PingingServer(after: "role\n")
        let silent = await #expect(throws: AnswerStream.FellSilent.self) {
            try await stream().read(server.bytes, silence: Silence(0.01)) { server.hangUp() }
        }
        #expect(silent?.isHalfway == false)
    }

    @Test func signsOfLifeDontKeepAModelThatStopsHalfway() async {
        let server = PingingServer(after: "text\n")
        let silent = await #expect(throws: AnswerStream.FellSilent.self) {
            try await stream(pause: 0.01).read(server.bytes, silence: Silence(Self.endless)) { server.hangUp() }
        }
        #expect(silent?.isHalfway == true)
    }

    /// Before the text only a thought is a step: it starts the whole limit anew, and not yet the shorter pause.
    @Test func aThoughtStartsTheSilenceAnew() async throws {
        #expect(try await delay(after: "role\n: ping\n: ping\n", pause: 0) == .zero)
        #expect(try await delay(after: "role\nthought\n: ping\n", pause: 0) >= .seconds(Self.endless / 2))
    }

    @Test func theFirstTextStartsTheShorterPause() async throws {
        #expect(try await delay(after: "thought\ntext\n", pause: Self.endless / 4) < .zero)
    }

    @Test func aBrokenConnectionIsSaidAsItIs() async {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("text\n", to: server)
        server.finish(throwing: URLError(.networkConnectionLost))
        await #expect(throws: URLError.self) {
            try await stream().read(bytes, silence: Silence(Self.endless)) {}
        }
    }

    /// However long it takes in all: only the time since the last step counts.
    @Test func everyStepStartsTheSilenceAnew() {
        let start = SuspendingClock().now
        func after(_ seconds: Int) -> SuspendingClock.Instant {
            start.advanced(by: .seconds(seconds))
        }
        let silence = Silence(600, from: start)
        #expect(silence.nextEnd(at: after(599)) == after(600))
        silence.isBroken(for: 120, at: after(60))
        #expect(silence.nextEnd(at: after(179)) == after(180))
        for minute in 2...60 {
            silence.isBroken(at: after(minute * 60))
        }
        #expect(silence.nextEnd(at: after(3719)) == after(3720))
        #expect(!silence.isOver)
        #expect(silence.nextEnd(at: after(3720)) == nil)
        #expect(silence.isOver)
    }
}
