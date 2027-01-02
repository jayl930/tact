import Foundation
import Testing
@testable import TactCore

/// Reading an answer while it is written. Lines with "text" in them have some of the summary.
@Suite struct AnswerStreamTests {
    private func stream(pause: TimeInterval) -> AnswerStream {
        AnswerStream(pause: pause) { String(bytes: $0, encoding: .utf8)?.contains("text") == true }
    }

    /// What a server sends, one byte after the other.
    private func send(_ text: String, to server: AsyncThrowingStream<UInt8, any Error>.Continuation) {
        for byte in text.utf8 {
            server.yield(byte)
        }
    }

    @Test func givesTheWholeAnswerAsItCame() async throws {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        let answer = "role\r\n\r\ntext 안녕\n\ntext, and no new line at the end"
        send(answer, to: server)
        server.finish()
        let read = try await stream(pause: 3600).read(bytes) {}
        #expect(read == Data(answer.utf8))
    }

    @Test func anAnswerThatFallsSilentHalfwayIsGivenUp() async {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("role\ntext\n", to: server)
        // Nothing comes any more, and the connection stays open until it is closed here.
        await #expect(throws: AnswerStream.FellSilent.self) {
            try await stream(pause: 0.01).read(bytes) { server.finish() }
        }
    }

    /// A request that is cancelled ends with an error of its own, which says nothing of why.
    @Test func itSaysThatItFellSilentWhateverEndsIt() async {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("text\n", to: server)
        await #expect(throws: AnswerStream.FellSilent.self) {
            try await stream(pause: 0.01).read(bytes) { server.finish(throwing: URLError(.cancelled)) }
        }
    }

    /// The model can read and think for longer than it may pause later. No pause at all would be allowed here.
    @Test func whatComesBeforeTheFirstTextStartsNoLimit() async throws {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("role\nthought\n", to: server)
        let reading = Task { try await stream(pause: 0).read(bytes) { server.finish() } }
        try await Task.sleep(for: .milliseconds(50))
        send("thought\n", to: server)
        server.finish()
        #expect(try await reading.value == Data("role\nthought\nthought\n".utf8))
    }

    @Test func aBrokenConnectionIsSaidAsItIs() async {
        let (bytes, server) = AsyncThrowingStream.makeStream(of: UInt8.self)
        send("text\n", to: server)
        server.finish(throwing: URLError(.networkConnectionLost))
        await #expect(throws: URLError.self) {
            try await stream(pause: 3600).read(bytes) {}
        }
    }

    /// However long it takes in all: only the time since the last line counts.
    @Test func everyLineStartsTheSilenceAnew() {
        let start = SuspendingClock().now
        func after(_ seconds: Int) -> SuspendingClock.Instant {
            start.advanced(by: .seconds(seconds))
        }
        let silence = Silence(120, from: start)
        #expect(silence.nextEnd(at: after(119)) == after(120))
        for minute in 1...60 {
            silence.isBroken(at: after(minute * 60))
        }
        #expect(silence.nextEnd(at: after(3719)) == after(3720))
        #expect(!silence.isOver)
        #expect(silence.nextEnd(at: after(3720)) == nil)
        #expect(silence.isOver)
    }
}
