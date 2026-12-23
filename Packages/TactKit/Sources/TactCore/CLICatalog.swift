import Foundation

/// How hard a model works on an answer, as its tool names it ("low", "medium").
public struct CLIEffort: Codable, Sendable, Hashable {
    public var value: String
    /// The tool's own words about it, in English.
    public var about: String

    public init(value: String, about: String = "") {
        self.value = value
        self.about = about
    }

    /// The effort levels' names in the app's language. A value Tact doesn't know stays as the tool says it.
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

/// A model the user's Codex or Claude Code offers.
public struct CLIModel: Codable, Sendable, Hashable, Identifiable {
    /// What the tool is run with: "gpt-6.2-sol", "opus".
    public var id: String
    /// "GPT-6.2-Sol".
    public var name: String
    public var about: String
    /// The one used when none is named.
    public var isDefault: Bool
    public var defaultEffort: String?
    public var efforts: [CLIEffort]
    /// The model the tool suggests instead, when this one is going away.
    public var upgrade: String?

    public init(id: String, name: String, about: String = "", isDefault: Bool = false, defaultEffort: String? = nil,
                efforts: [CLIEffort] = [], upgrade: String? = nil) {
        self.id = id
        self.name = name
        self.about = about
        self.isDefault = isDefault
        self.defaultEffort = defaultEffort
        self.efforts = efforts
        self.upgrade = upgrade
    }
}

/// What the user's Codex or Claude Code says about itself: whether it is signed in, and the models it
/// offers now. Tact keeps no list of its own, so a new model shows up without an update of Tact.
public struct CLICatalog: Codable, Sendable, Equatable {
    public var signedIn: Bool
    /// "pro", "plus", "max": the account's plan, if it said.
    public var plan: String?
    public var models: [CLIModel]

    public init(signedIn: Bool, plan: String? = nil, models: [CLIModel] = []) {
        self.signedIn = signedIn
        self.plan = plan
        self.models = models
    }

    /// The model used when none is named.
    public var defaultModel: CLIModel? { models.first(where: \.isDefault) ?? models.first }

    /// The effort a model uses when none is named.
    public func defaultEffort(of model: String?) -> String? {
        (model.flatMap { id in models.first { $0.id == id } } ?? defaultModel)?.defaultEffort
    }
}
