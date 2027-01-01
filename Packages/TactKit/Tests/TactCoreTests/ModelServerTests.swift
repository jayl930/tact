import Foundation
import Testing
@testable import TactCore

/// The address of the user's own server, and what a service says that goes wrong.
@Suite struct ModelServerTests {
    private func connection(_ server: String, model: String = "m1") -> ModelConnection {
        ModelConnection(service: .custom, server: server, model: model)
    }

    @Test func saysWhyAnAddressIsRefusedOnceThereIsOne() {
        #expect(connection("").addressFailure == nil)
        #expect(connection(" \n").addressFailure == nil)
        #expect(connection("http://llm.example.com/v1").addressFailure == .insecureAddress)
        #expect(connection("llm.example.com/v1").addressFailure == .invalidAddress)
        #expect(connection("http://localhost:1234/v1").addressFailure == nil)
        #expect(connection("https://llm.example.com/v1").addressFailure == nil)
        // Left from before, while another service is chosen.
        #expect(ModelConnection(service: .openai, server: "http://llm.example.com/v1").addressFailure == nil)
    }

    @Test(arguments: [
        "http://localhost:11434", "http://127.0.0.1:11434/v1", "http://[::1]:11434/v1/chat/completions", "https://LOCALHOST:11434/v1",
    ])
    func thisMacsOllamaHasItsOwnPlugin(_ server: String) {
        let failure = PluginFailure.model(.ollamaServer)
        #expect(connection(server).addressFailure == failure)
        #expect(throws: failure) { try ModelClient.request(connection(server), key: "", values: [:], timeout: 60).get() }
        #expect(throws: failure) { try ModelClient.modelsRequest(connection(server), key: "").get() }
    }

    @Test func anotherServerIsNoOllama() {
        #expect(connection("http://localhost:1234/v1").addressFailure == nil)
        #expect(connection("https://llm.example.com:11434/v1").addressFailure == nil)
    }

    /// Without a good address there is no list to choose a model from.
    @Test func theAddressIsCheckedBeforeTheModel() {
        #expect(throws: PluginFailure.insecureAddress) {
            try ModelClient.request(connection("http://llm.example.com/v1", model: ""), key: "", values: [:], timeout: 60).get()
        }
        #expect(throws: PluginFailure.model(.noModel)) {
            try ModelClient.request(connection("http://localhost:1234/v1", model: ""), key: "", values: [:], timeout: 60).get()
        }
    }

    @Test func aServerOfTheUsersOwnHasTimeToLoadItsModel() {
        for service in ModelService.allCases {
            #expect(ModelClient.testTimeout(of: service) == (service == .custom ? 180 : 60))
        }
    }

    @Test func aKeyIsNeverPartOfWhatIsShown() {
        let keys = ["sk-abc123", "", " \n"]
        #expect(PluginFailure.said(.forbidden, "Key sk-abc123 has no access").hiding(keys) == .said(.forbidden, "Key •••• has no access"))
        #expect(PluginFailure.status(500, "sk-abc123, sk-abc123").hiding(keys) == .status(500, "••••, ••••"))
        #expect(PluginFailure.noSummary(#"{"key":"sk-abc123"}"#).hiding(keys) == .noSummary(#"{"key":"••••"}"#))
        #expect(PluginFailure.status(400, "Token sk-abc123").hiding(["Bearer sk-abc123"]) == .status(400, "Token ••••"))
        #expect(PluginFailure.model(.busy).hiding(keys) == .model(.busy))
    }
}
