import Foundation
import Synchronization
import Testing
@testable import TactCore

/// Whether the Mac is free, and how often that was asked while it wasn't.
private final class Mac: Sendable {
    private struct State: Sendable {
        var isFree = true
        var looks = 0
        var told: [SummaryStep?] = []
    }

    private let state = Mutex(State())

    var looks: Int { state.withLock { $0.looks } }
    var told: [SummaryStep?] { state.withLock { $0.told } }
    var run: SummaryRun {
        SummaryRun(progress: { step in self.state.withLock { $0.told.append(step) } }, macIsFree: { self.look() })
    }

    func set(isFree: Bool) {
        state.withLock { $0.isFree = isFree }
    }

    private func look() -> Bool {
        state.withLock { state in
            state.looks += state.isFree ? 0 : 1
            return state.isFree
        }
    }
}

/// An Ollama that writes notes to everything. A recording starts while it writes the first ones.
private actor WritingOllama {
    private let mac: Mac
    private(set) var paths: [String] = []

    init(_ mac: Mac) {
        self.mac = mac
    }

    nonisolated var server: OllamaServer {
        OllamaServer(fetch: { await self.answer($0) })
    }

    private func answer(_ request: URLRequest) -> Result<(status: Int, data: Data), PluginFailure> {
        let path = request.url?.path ?? ""
        paths.append(path)
        switch path {
        case "/api/version":
            return .success((status: 200, data: Data(#"{"version":"0.12.6"}"#.utf8)))
        case "/api/chat":
            if paths.filter({ $0 == path }).count == 1 {
                mac.set(isFree: false)
            }
            let answer = ###"{"message":{"content":"## Venue\n- The hall is free."},"done_reason":"stop"}"###
            return .success((status: 200, data: Data(answer.utf8)))
        default:
            return .success((status: 200, data: Data("{}".utf8)))
        }
    }
}

@Suite struct OllamaWaitTests {
    private func wait(until isTrue: @Sendable () async -> Bool) async {
        for _ in 0..<2000 {
            if await isTrue() {
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// 40 minutes, so there are two parts to take notes of.
    private var values: [PluginValue: String] {
        var values = PluginSample.values(.english)
        values[.timedTranscript] = stride(from: 0, to: 40 * 60, by: 30).map { second in
            "[\(TranscriptRenderer.timestamp(Double(second)))] Mina: We talked about the hall."
        }
        .joined(separator: "\n")
        return values
    }

    @Test func aRecordingInBetweenFreesTheModelAndTheSummaryGoesOnAfterIt() async throws {
        let mac = Mac()
        let ollama = WritingOllama(mac)
        var summary = OllamaSummary(connection: OllamaConnection(model: "gemma4:12b"), values: values, run: mac.run)
        summary.server = ollama.server
        summary.turns = CLITurns()
        summary.memory = OllamaMemory()
        summary.pause = .milliseconds(5)
        let writing = Task { [summary] in await summary.make() }
        await wait { mac.looks >= 5 }
        // Freed once, not at every look, and nothing is asked meanwhile.
        #expect(await ollama.paths == ["/api/version", "/api/show", "/api/chat", "/api/generate"])
        #expect(mac.told.last == .waiting)

        mac.set(isFree: true)
        #expect(try await writing.value.get().contains("## 1. Venue\n"))
        #expect(mac.told.prefix(5) == [nil, .notes(1, total: 2), .notes(2, total: 2), .waiting, .notes(2, total: 2)])
        #expect(await ollama.paths.dropFirst(4).first == "/api/chat")
        #expect(await ollama.paths.last == "/api/generate")
    }

    @Test func seesWhetherOllamaRuns() async {
        func runs(_ answer: Result<(status: Int, data: Data), PluginFailure>) async -> Bool {
            await OllamaClient.isRunning(OllamaServer(fetch: { _ in answer }))
        }
        #expect(await runs(.success((status: 200, data: Data(#"{"version":"0.12.6"}"#.utf8)))))
        // Too old, which is said when it is asked for a summary.
        #expect(await runs(.success((status: 200, data: Data(#"{"version":"0.11.0"}"#.utf8)))))
        #expect(await !runs(.success((status: 200, data: Data("hello".utf8)))))
        #expect(await !runs(.failure(.network("Could not connect to the server."))))
        #expect(await !runs(.failure(.timedOut)))
    }

    @Test func aShortQuestionSaysItsOwnLimit() async {
        let slow = OllamaServer(fetch: { _ in .failure(.timedOut) })
        #expect(await slow.problem() == .model(.timedOut(seconds: 30)))
    }
}
