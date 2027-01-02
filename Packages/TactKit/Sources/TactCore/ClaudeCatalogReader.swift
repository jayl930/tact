import Foundation

/// Asks Claude Code whether it is signed in, and for the models it offers: the greeting a program that
/// runs it gets back before any message is sent. Neither uses any of the user's plan.
public enum ClaudeCatalogReader {
    public static func read(_ install: CLIInstall, timeout: TimeInterval = PluginClient.testTimeout) async -> Result<CLICatalog, PluginFailure> {
        let install = ClaudeClient.environment(install)
        let folder = FileManager.default.temporaryDirectory
        let limit = CLILimit(total: timeout)
        do {
            async let status = CLIRun.run(install, arguments: ["auth", "status", "--json"], folder: folder, text: "", limit: limit)
            async let greeting = CLIRun.run(install, arguments: greetingArguments, folder: folder, text: greetingRequest, limit: limit)
            let (account, hello) = try await (status, greeting)
            guard account.timedOut == nil, hello.timedOut == nil else {
                return .failure(.timedOut)
            }
            guard let models = hello.lines.lazy.compactMap(Self.models(line:)).first else {
                let said = hello.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(ClaudeClient.failure(said.isEmpty ? .message("\(hello.exit)") : .errorText(said)))
            }
            let (signedIn, plan) = Self.account(in: account.lines.joined(separator: "\n"))
            return .success(CLICatalog(signedIn: signedIn, plan: plan, models: models))
        } catch {
            return .failure(.cli(.claude, .missing))
        }
    }

    /// The model the list marks as the one used when none is named; nil if it couldn't be read.
    static func defaultModel(_ install: CLIInstall, timeout: TimeInterval = 20) async -> String? {
        let hello = try? await CLIRun.run(ClaudeClient.environment(install), arguments: greetingArguments,
                                          folder: FileManager.default.temporaryDirectory, text: greetingRequest,
                                          limit: CLILimit(total: timeout))
        return hello?.lines.lazy.compactMap(Self.models(line:)).first?.first(where: \.isDefault)?.id
    }

    static let greetingArguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--no-session-persistence",
        "--safe-mode", "--strict-mcp-config", "--tools", "",
    ]
    static let greetingRequest = #"{"type":"control_request","request_id":"tact","request":{"subtype":"initialize"}}"# + "\n"

    /// `{"loggedIn": true, "subscriptionType": "max"}`.
    static func account(in output: String) -> (signedIn: Bool, plan: String?) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else {
            return (false, nil)
        }
        return (object["loggedIn"] as? Bool ?? false, object["subscriptionType"] as? String)
    }

    /// The models in the answer to the greeting; nil for any other line.
    static func models(line: String) -> [CLIModel]? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              object["type"] as? String == "control_response",
              let answer = (object["response"] as? [String: Any])?["response"] as? [String: Any],
              let entries = answer["models"] as? [[String: Any]] else {
            return nil
        }
        // "default" is not a model of its own but the one of the others that is used when none is named.
        let standard = entries.first { $0["value"] as? String == "default" }
        let standardID = standard.flatMap(resolved)
        var models = entries.compactMap { entry -> CLIModel? in
            guard let id = entry["value"] as? String, id != "default" else {
                return nil
            }
            return model(entry, id: id, isDefault: standardID != nil && resolved(entry) == standardID)
        }
        // More than one name can lead to it: the first is enough. If none does, it is listed by itself.
        if let first = models.firstIndex(where: \.isDefault) {
            for index in models.indices where index != first {
                models[index].isDefault = false
            }
        } else if let standard {
            models.insert(model(standard, id: "default", isDefault: true, name: standardID), at: 0)
        }
        return models
    }

    /// "claude-opus-5-6", without a mark like "[1m]" for a longer context.
    private static func resolved(_ entry: [String: Any]) -> String? {
        (entry["resolvedModel"] as? String)?.split(separator: "[").first.map(String.init)
    }

    private static func model(_ entry: [String: Any], id: String, isDefault: Bool, name: String? = nil) -> CLIModel {
        let about = entry["description"] as? String ?? ""
        let short = entry["displayName"] as? String ?? id
        // "Opus 5.6 · For complex work": the name with its version is said there.
        let full = about.components(separatedBy: " · ").first ?? ""
        let efforts = entry["supportedEffortLevels"] as? [String] ?? []
        return CLIModel(id: id, name: name ?? (full.hasPrefix(short) && full.count < 40 ? full : short), about: about,
                        isDefault: isDefault, efforts: efforts.map { CLIEffort(value: $0) })
    }
}
