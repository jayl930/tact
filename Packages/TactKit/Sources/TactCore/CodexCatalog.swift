import Foundation

/// How hard a model works on an answer, as Codex names it ("low", "medium").
public struct CodexEffort: Codable, Sendable, Hashable {
    public var value: String
    /// Codex's own words about it, in English.
    public var about: String

    public init(value: String, about: String = "") {
        self.value = value
        self.about = about
    }

    /// The words Claude's Korean screens use for effort. A value Tact doesn't know stays as Codex says it.
    public static func name(_ value: String, _ language: AppLanguage) -> String {
        switch value {
        case "low": language.pick("Low", "낮음")
        case "medium": language.pick("Medium", "중간")
        case "high": language.pick("High", "높음")
        case "xhigh": language.pick("Extra high", "매우 높음")
        case "max": language.pick("Max", "최대")
        default: value
        }
    }
}

/// A model the user's Codex offers.
public struct CodexModel: Codable, Sendable, Hashable, Identifiable {
    /// What Codex is run with: "gpt-6.2-sol".
    public var id: String
    /// "GPT-6.2-Sol".
    public var name: String
    public var about: String
    /// The one Codex uses when none is named.
    public var isDefault: Bool
    public var defaultEffort: String?
    public var efforts: [CodexEffort]
    /// The model Codex suggests instead, when this one is going away.
    public var upgrade: String?

    public init(id: String, name: String, about: String = "", isDefault: Bool = false, defaultEffort: String? = nil,
                efforts: [CodexEffort] = [], upgrade: String? = nil) {
        self.id = id
        self.name = name
        self.about = about
        self.isDefault = isDefault
        self.defaultEffort = defaultEffort
        self.efforts = efforts
        self.upgrade = upgrade
    }
}

/// What the user's Codex says about itself: whether it is signed in, and the models it offers now. Tact
/// keeps no list of its own, so a new model shows up without an update of Tact.
public struct CodexCatalog: Codable, Sendable, Equatable {
    public var signedIn: Bool
    /// "pro", "plus": the ChatGPT plan, if Codex said.
    public var plan: String?
    public var models: [CodexModel]

    public init(signedIn: Bool, plan: String? = nil, models: [CodexModel] = []) {
        self.signedIn = signedIn
        self.plan = plan
        self.models = models
    }

    /// The model Codex uses when none is named.
    public var defaultModel: CodexModel? { models.first(where: \.isDefault) ?? models.first }

    /// The effort a model uses when none is named.
    public func defaultEffort(of model: String?) -> String? {
        (model.flatMap { id in models.first { $0.id == id } } ?? defaultModel)?.defaultEffort
    }
}

/// Asks Codex's app server for the catalog: a short exchange of JSON lines on its standard input and
/// output, which ends when Tact closes the input.
public enum CodexCatalogReader {
    static let pageLimit = 5

    public static func read(_ install: CodexInstall, timeout: TimeInterval = 20) async -> Result<CodexCatalog, PluginFailure> {
        let process: ChildProcess
        do {
            process = try ChildProcess(install.executable, arguments: ["app-server"], environment: install.environment,
                                       directory: FileManager.default.temporaryDirectory)
        } catch {
            return .failure(.codexMissing)
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled {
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
        var catalog = CodexCatalog(signedIn: false)
        var waiting: Set<Int> = [2, 3]
        var pages = 1
        for await line in process.lines {
            guard let answer = Answer(line: line), waiting.contains(answer.id) else {
                continue
            }
            waiting.remove(answer.id)
            if let error = answer.error {
                return .failure(.codexOutdated(error))
            }
            if answer.id == 2 {
                (catalog.signedIn, catalog.plan) = Self.account(in: answer.result)
            } else {
                let (models, next) = Self.models(in: answer.result)
                catalog.models += models
                if let next, pages < pageLimit {
                    pages += 1
                    let id = 2 + pages
                    waiting.insert(id)
                    send(process, ["method": "model/list", "id": id, "params": ["cursor": next]])
                }
            }
            if waiting.isEmpty {
                return .success(catalog)
            }
        }
        // It ended or was stopped before it answered.
        let said = process.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(said.isEmpty ? .codexTimedOut(1) : CodexClient.failure(said))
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
    static func models(in result: [String: Any]) -> (models: [CodexModel], next: String?) {
        let entries = result["data"] as? [[String: Any]] ?? []
        let models = entries.compactMap { entry -> CodexModel? in
            guard entry["hidden"] as? Bool != true, let id = entry["model"] as? String ?? entry["id"] as? String else {
                return nil
            }
            let efforts = (entry["supportedReasoningEfforts"] as? [[String: Any]] ?? []).compactMap { effort -> CodexEffort? in
                (effort["reasoningEffort"] as? String).map { CodexEffort(value: $0, about: effort["description"] as? String ?? "") }
            }
            return CodexModel(id: id, name: entry["displayName"] as? String ?? id, about: entry["description"] as? String ?? "",
                              isDefault: entry["isDefault"] as? Bool ?? false,
                              defaultEffort: entry["defaultReasoningEffort"] as? String, efforts: efforts,
                              upgrade: (entry["upgradeInfo"] as? [String: Any])?["model"] as? String ?? entry["upgrade"] as? String)
        }
        return (models, result["nextCursor"] as? String)
    }
}
