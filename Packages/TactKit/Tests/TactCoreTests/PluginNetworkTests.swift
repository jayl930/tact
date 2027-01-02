import Foundation
import Testing
@testable import TactCore

@Suite struct PluginNetworkTests {
    private func made(_ address: String) throws -> URLRequest {
        URLRequest(url: try #require(URL(string: address)), timeoutInterval: 300)
    }

    @Test func onlyAnAnswerThatComesWholeHasALimitInAll() throws {
        let request = try made("https://api.example.com/v1/messages")
        #expect(PluginClient.configuration(for: request).timeoutIntervalForResource == 300)
        let streams = PluginClient.configuration(for: request, streams: true)
        #expect(streams.timeoutIntervalForResource == URLSessionConfiguration.ephemeral.timeoutIntervalForResource)
        // A missing network is told at once.
        #expect(!streams.waitsForConnectivity)
    }

    @Test(arguments: ["http://127.0.0.1:11434/api/chat", "http://LOCALHOST:1234/v1/chat/completions"])
    func whatIsForThisMacGoesThroughNoProxy(_ address: String) throws {
        let request = try made(address)
        #expect(PluginClient.configuration(for: request).connectionProxyDictionary?.isEmpty == true)
        #expect(PluginClient.configuration(for: request, streams: true).connectionProxyDictionary?.isEmpty == true)
        let other = try made("https://api.example.com/v1/messages")
        #expect(PluginClient.configuration(for: other).connectionProxyDictionary == nil)
    }

    @Test func onlyAMissingNetworkIsOffline() throws {
        let request = try made("https://api.example.com/v1/messages")
        func failure(_ code: URLError.Code) -> PluginFailure {
            PluginClient.failure(URLError(code), of: request)
        }
        let codes: [URLError.Code] = [.notConnectedToInternet, .dataNotAllowed, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed]
        for code in codes {
            #expect(failure(code) == .offline(URLError(code).localizedDescription))
            #expect(failure(code).isOffline)
        }
        // The server was found, and something is wrong with it or with what it says.
        let others: [URLError.Code] = [.cannotConnectToHost, .secureConnectionFailed, .serverCertificateUntrusted, .badServerResponse, .cancelled]
        for code in others {
            #expect(failure(code) == .network(URLError(code).localizedDescription))
            #expect(!failure(code).isOffline)
        }
        #expect(failure(.timedOut) == .timedOut)
        #expect(!PluginFailure.timedOut.isOffline)
        #expect(PluginFailure.said(.offline(""), "x").isOffline)
    }

    /// Nothing but the server itself can be in the way: no network brings it back.
    @Test func aServerOnThisMacIsNeverOffline() throws {
        let request = try made("http://127.0.0.1:11434/api/chat")
        for code in [URLError.Code.networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet] {
            #expect(PluginClient.failure(URLError(code), of: request) == .network(URLError(code).localizedDescription))
        }
    }

    @Test func onlyTheNetworkALimitOrTheTimeKeepAPluginThatWorked() {
        let temporary: [PluginFailure] = [
            .network("The network connection was lost."), .timedOut, .status(429, ""), .cli(.codex, .limit), .cli(.claude, .timedOut(3)),
            .cli(.codex, .shellSilent),
            .model(.busy), .model(.noCredit), .model(.timedOut(seconds: 60)), .model(.ollamaNotRunning),
            .said(.model(.busy), "Slow down"), .offline("The network connection was lost."), .interrupted("aborted"), .keysUnreadable,
        ]
        #expect(temporary.allSatisfy { $0.isTemporary })
        let others: [PluginFailure] = [
            .refused, .notFound, .status(500, ""), .invalidAddress, .noSummary(""), .cli(.codex, .signedOut), .cli(.claude, .missing),
            .model(.modelMissing), .model(.ollamaOutdated("0.1.0")), .forbidden, .said(.forbidden, "No access"),
        ]
        #expect(!others.contains { $0.isTemporary })
    }
}
