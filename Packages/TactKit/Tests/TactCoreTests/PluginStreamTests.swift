import Foundation
import Synchronization
import Testing
@testable import TactCore

/// Stands in for the network: each test's server has a name of its own.
private final class FakeServer: URLProtocol {
    struct Answer: Sendable {
        var status: Int
        var body: String
        /// It hangs up after the body. Otherwise the connection stays open and nothing more comes.
        var hangsUp: Bool
        /// Told when the request is over for the server.
        var left: AsyncStream<Void>.Continuation
    }

    static let answers = Mutex<[String: Answer]>([:])

    private var answer: Answer? {
        let host = request.url?.host ?? ""
        return Self.answers.withLock { $0[host] }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let answer, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "text/event-stream"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        if answer.hangsUp {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        answer?.left.yield()
    }
}

/// An answer that is read while it is written, from the request to its end.
@Suite(.timeLimit(.minutes(1))) struct PluginStreamTests {
    private static let endless: TimeInterval = 36_000
    private static let piece = #"data: {"choices":[{"delta":{"content":"요약"},"finish_reason":"stop"}]}"# + "\n\n"

    private struct Call {
        var request: URLRequest
        var setup: URLSessionConfiguration
        var left: AsyncStream<Void>
    }

    private func call(_ body: String, status: Int = 200, hangsUp: Bool = false, timeout: TimeInterval = PluginStreamTests.endless) throws -> Call {
        let host = UUID().uuidString.lowercased() + ".example.com"
        let (left, leaving) = AsyncStream.makeStream(of: Void.self)
        let answer = FakeServer.Answer(status: status, body: body, hangsUp: hangsUp, left: leaving)
        FakeServer.answers.withLock { $0[host] = answer }
        let request = URLRequest(url: try #require(URL(string: "https://\(host)/v1/chat/completions")), timeoutInterval: timeout)
        let setup = PluginClient.configuration(for: request, streams: true)
        setup.protocolClasses = [FakeServer.self]
        return Call(request: request, setup: setup, left: left)
    }

    private func first(of signals: AsyncStream<Void>) async {
        for await _ in signals {
            return
        }
    }

    @Test func theLastEventEndsTheRequest() async throws {
        let body = Self.piece + "data: [DONE]\n"
        let call = try call(body)
        let result = await PluginClient.stream(call.request, over: call.setup) { ModelAnswer.line($0, from: .openai) }
        let answer = try result.get()
        #expect(answer.status == 200)
        #expect(answer.data == Data(body.utf8))
        await first(of: call.left)
    }

    @Test func anotherStatusIsHandedBackWithWhatWasSaid() async throws {
        let body = #"{"error":{"message":"Slow down"}}"#
        let call = try call(body, status: 503, hangsUp: true)
        let answer = try await PluginClient.stream(call.request, over: call.setup) { ModelAnswer.line($0, from: .openai) }.get()
        #expect(answer.status == 503)
        #expect(answer.data == Data(body.utf8))
    }

    /// A model on this Mac goes on writing until its request is gone.
    @Test func cancellingEndsTheRequest() async throws {
        let call = try call(Self.piece)
        let (lines, heard) = AsyncStream.makeStream(of: Void.self)
        let (request, setup) = (call.request, call.setup)
        let asking = Task {
            await PluginClient.stream(request, over: setup) { line in
                heard.yield()
                return ModelAnswer.line(line, from: .openai)
            }
        }
        await first(of: lines)
        asking.cancel()
        guard case .failure = await asking.value else {
            Issue.record("It was cancelled")
            return
        }
        await first(of: call.left)
    }

    @Test func aModelThatNeverBeginsIsGivenUpAtTheRequestsLimit() async throws {
        let call = try call(": keep-alive\n\n", timeout: 0.2)
        let result = await PluginClient.stream(call.request, over: call.setup) { ModelAnswer.line($0, from: .openai) }
        guard case .failure(let failure) = result else {
            Issue.record("Nothing was written")
            return
        }
        #expect(failure == .timedOut)
    }

    @Test func aModelThatStopsHalfwayIsGivenUpAfterThePause() async throws {
        let call = try call(Self.piece)
        let result = await PluginClient.stream(call.request, pause: 0.01, over: call.setup) { ModelAnswer.line($0, from: .openai) }
        guard case .failure(let failure) = result else {
            Issue.record("It never came to its end")
            return
        }
        #expect(failure == .model(.timedOut(seconds: 0)))
    }
}
