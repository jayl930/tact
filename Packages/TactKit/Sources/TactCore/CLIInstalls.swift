import Foundation

/// What a search for a tool found.
struct CLISearch: Sendable, Equatable {
    /// Nil when it is nowhere Tact looked.
    var install: CLIInstall?
    /// Whether Tact could look everywhere. Without the login shell's answer, a tool that wasn't found can still be there,
    /// and one that was can lack the PATH it needs.
    var isCertain: Bool
}

/// Where the user's own Codex and Claude Code are. Each is looked for once and kept until its file is gone or the user looks
/// again: a search starts their login shell, which can take seconds.
public actor CLIInstalls {
    public static let shared = CLIInstalls()

    private struct Place: Hashable {
        let tool: CLITool
        /// The file the user chose, if they did.
        let preferred: String?
    }

    private struct Search {
        let id: UUID
        let task: Task<CLISearch, Never>
    }

    private var kept: [Place: CLIInstall] = [:]
    private var searches: [Place: Search] = [:]
    /// The model Claude Code's list marks as its default.
    private var defaultModel: String?
    private var asking: Task<String?, Never>?
    private let find: @Sendable (CLITool, String?) async -> CLISearch
    /// Asks Claude Code for its default model.
    private let ask: @Sendable (CLIInstall) async -> String?

    init(find: @escaping @Sendable (CLITool, String?) async -> CLISearch = { await CLILocator.find($0, preferred: $1) },
         ask: @escaping @Sendable (CLIInstall) async -> String? = { await ClaudeCatalogReader.defaultModel($0) }) {
        self.find = find
        self.ask = ask
    }

    /// Where `tool` is: at `preferred` if the user chose a file, else where it was found. Who asks while it is being looked
    /// for waits for that search. `again` is for the user, who can have installed or moved it. A cancelled task stops
    /// waiting at once; the search goes on for whoever asks next.
    public func install(of tool: CLITool, preferred: String?, again: Bool = false) async -> Result<CLIInstall, CLIFailure> {
        let chosen = preferred?.trimmingCharacters(in: .whitespaces) ?? ""
        let place = Place(tool: tool, preferred: chosen.isEmpty ? nil : chosen)
        if !again, let install = kept[place], FileManager.default.isExecutableFile(atPath: install.executable.path) {
            return .success(install)
        }
        kept[place] = nil
        let search: Search
        if !again, let underWay = searches[place] {
            search = underWay
        } else {
            search = start(place)
            searches[place] = search
        }
        guard let result = await Self.answer(of: search.task) else {
            return .failure(.failed(""))
        }
        if let install = result.install {
            return .success(install)
        }
        return .failure(result.isCertain ? .missing : .shellSilent)
    }

    private func start(_ place: Place) -> Search {
        let id = UUID()
        let task = Task<CLISearch, Never> {
            let result = await find(place.tool, place.preferred)
            // Not if the user looked again meanwhile.
            if searches[place]?.id == id {
                searches[place] = nil
                kept[place] = result.isCertain ? result.install : nil
            }
            return result
        }
        return Search(id: id, task: task)
    }

    /// What the task gives, or nil at once when the one who waits for it is cancelled. The task itself goes on.
    private static func answer<Value: Sendable>(of task: Task<Value, Never>) async -> Value? {
        let (answers, continuation) = AsyncStream<Value>.makeStream()
        Task<Void, Never> {
            continuation.yield(await task.value)
            continuation.finish()
        }
        // A stream ends for a cancelled reader.
        for await answer in answers {
            return answer
        }
        return nil
    }

    /// The model Claude Code uses when none is named, by the list it gives. It is asked only when no list was read since
    /// Tact started. Nil if it didn't say, or when the one who asks is cancelled.
    func defaultModel(of install: CLIInstall) async -> String? {
        if let defaultModel {
            return defaultModel
        }
        let task: Task<String?, Never>
        if let asking {
            task = asking
        } else {
            task = startAsking(install)
            asking = task
        }
        let answer = await Self.answer(of: task)
        return answer.flatMap { $0 }
    }

    private func startAsking(_ install: CLIInstall) -> Task<String?, Never> {
        Task<String?, Never> {
            let model = await ask(install)
            asking = nil
            if defaultModel == nil {
                defaultModel = model
            }
            return model
        }
    }

    func forgetDefaultModel() {
        defaultModel = nil
    }

    /// Takes the default model from a list that was just read. One kept from an earlier launch doesn't count: another model
    /// can be the default by now.
    public func note(_ catalog: CLICatalog, of tool: CLITool) {
        guard tool == .claude, let model = catalog.models.first(where: \.isDefault) else {
            return
        }
        defaultModel = model.id
    }
}
