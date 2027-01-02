import Foundation
import os

/// Asks Codex's app server for the catalog: a short exchange of JSON lines on its standard input and
/// output, which ends when Tact closes the input.
public enum CodexCatalogReader {
    public static func read(_ install: CLIInstall, timeout: TimeInterval = PluginClient.testTimeout) async -> Result<CLICatalog, PluginFailure> {
        let process: ChildProcess
        do {
            process = try ChildProcess(install.executable, arguments: ["app-server"], environment: install.environment,
                                       directory: FileManager.default.temporaryDirectory)
        } catch {
            return .failure(.cli(.codex, .missing))
        }
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled {
                timedOut.withLock { $0 = true }
                process.stop(grace: 1)
            }
        }
        defer {
            timer.cancel()
            process.closeInput()
            process.stop(grace: 1)
        }
        let version = install.version ?? "0"
        send(process, ["method": "initialize", "id": 1,
                       "params": ["clientInfo": ["name": "tact", "title": "Tact", "version": version]]])
        send(process, ["method": "initialized"])
        send(process, ["method": "account/read", "id": 2, "params": [String: Any]()])
        send(process, ["method": "model/list", "id": 3, "params": [String: Any]()])
        var catalog = CLICatalog(signedIn: false)
        var waiting: Set<Int> = [2, 3]
        // One that comes back would lead around in a circle.
        var cursors = Set<String>()
        for await line in process.lines {
            guard let answer = Answer(line: line), waiting.contains(answer.id) else {
                continue
            }
            waiting.remove(answer.id)
            if let error = answer.error {
                return .failure(.cli(.codex, .outdated(error)))
            }
            if answer.id == 2 {
                (catalog.signedIn, catalog.plan) = Self.account(in: answer.result)
            } else {
                let (models, next) = Self.models(in: answer.result)
                catalog.models += models
                if let next, cursors.insert(next).inserted {
                    let id = 3 + cursors.count
                    waiting.insert(id)
                    send(process, ["method": "model/list", "id": id, "params": ["cursor": next]])
                }
            }
            if waiting.isEmpty {
                return .success(catalog)
            }
        }
        // It ended or was stopped before it answered. One that only closed its output is done too.
        process.stop(grace: 1)
        let exit = await process.exit()
        guard !timedOut.withLock({ $0 }) else {
            return .failure(.timedOut)
        }
        let said = await process.errorText().trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(CodexClient.failure(said.isEmpty ? .message("\(exit)") : .errorText(said)))
    }

    private static func send(_ process: ChildProcess, _ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else {
            return
        }
        data.append(0x0A)
        process.send(data, last: false)
    }

    /// A reply to one of Tact's requests: its id, and its result or error.
    struct Answer {
        let id: Int
        let result: [String: Any]
        let error: String?

        init?(line: String) {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let id = object["id"] as? Int, object["method"] == nil else {
                return nil
            }
            self.id = id
            result = object["result"] as? [String: Any] ?? [:]
            error = (object["error"] as? [String: Any]).map { $0["message"] as? String ?? "error" }
        }
    }

    /// `{"account": {"type": "chatgpt", "planType": "pro"}}`, or a null account when signed out.
    static func account(in result: [String: Any]) -> (signedIn: Bool, plan: String?) {
        guard let account = result["account"] as? [String: Any] else {
            return (false, nil)
        }
        return (true, account["planType"] as? String)
    }

    /// `{"data": [...], "nextCursor": null}`. Hidden models are left out.
    static func models(in result: [String: Any]) -> (models: [CLIModel], next: String?) {
        let entries = result["data"] as? [[String: Any]] ?? []
        let models = entries.compactMap { entry -> CLIModel? in
            guard entry["hidden"] as? Bool != true, let id = entry["model"] as? String ?? entry["id"] as? String else {
                return nil
            }
            let efforts = (entry["supportedReasoningEfforts"] as? [[String: Any]] ?? []).compactMap { effort -> CLIEffort? in
                (effort["reasoningEffort"] as? String).map { CLIEffort(value: $0, about: effort["description"] as? String ?? "") }
            }
            return CLIModel(id: id, name: entry["displayName"] as? String ?? id, about: entry["description"] as? String ?? "",
                              isDefault: entry["isDefault"] as? Bool ?? false,
                              defaultEffort: entry["defaultReasoningEffort"] as? String, efforts: efforts,
                              upgrade: (entry["upgradeInfo"] as? [String: Any])?["model"] as? String ?? entry["upgrade"] as? String)
        }
        return (models, result["nextCursor"] as? String)
    }
}
