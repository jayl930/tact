import Foundation
import Testing
@testable import TactCore

@Suite struct PluginNetworkTests {
    private func configuration(_ address: String, waits: Bool) throws -> URLSessionConfiguration {
        let request = URLRequest(url: try #require(URL(string: address)), timeoutInterval: 300)
        return PluginClient.configuration(for: request, waitsForNetwork: waits)
    }

    @Test func aSummaryWaitsForTheNetworkWithinItsTimeAndATestDoesNot() throws {
        let summary = try configuration("https://api.example.com/v1/messages", waits: true)
        #expect(summary.waitsForConnectivity)
        #expect(summary.timeoutIntervalForResource == 300)
        #expect(try !configuration("https://api.example.com/v1/messages", waits: false).waitsForConnectivity)
    }

    /// Ollama or a server of the user's own that doesn't run would be waited for to the end of the limit.
    @Test(arguments: ["http://127.0.0.1:11434/api/chat", "http://localhost:1234/v1/chat/completions"])
    func aServerOnThisMacIsNeverWaitedFor(_ address: String) throws {
        #expect(try !configuration(address, waits: true).waitsForConnectivity)
    }

    @Test func onlyTheNetworkALimitOrTheTimeKeepAPluginThatWorked() {
        let temporary: [PluginFailure] = [
            .network("The network connection was lost."), .timedOut, .status(429, ""), .cli(.codex, .limit), .cli(.claude, .timedOut(3)),
            .model(.busy), .model(.noCredit), .model(.timedOut(seconds: 60)), .model(.ollamaNotRunning),
            .said(.model(.busy), "Slow down"),
        ]
        #expect(temporary.allSatisfy { $0.isTemporary })
        let others: [PluginFailure] = [
            .refused, .notFound, .status(500, ""), .invalidAddress, .noSummary(""), .cli(.codex, .signedOut), .cli(.claude, .missing),
            .model(.modelMissing), .model(.ollamaOutdated("0.1.0")), .forbidden, .said(.forbidden, "No access"),
        ]
        #expect(!others.contains { $0.isTemporary })
    }
}
