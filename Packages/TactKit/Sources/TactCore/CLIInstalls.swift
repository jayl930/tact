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

    init(find: @escaping @Sendable (CLITool, String?) async -> CLISearch = { await CLILocator.find($0, preferred: $1) }) {
        self.find = find
    }

    /// Where `tool` is: at `preferred` if the user chose a file, else where it was found. Who asks while it is being looked
    /// for waits for that search. `again` is for the user, who can have installed or moved it.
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
            search = Search(id: UUID(), task: Task { [find] in await find(tool, place.preferred) })
            searches[place] = search
        }
        let result = await search.task.value
        // The first to hear of it keeps it, unless the user looked again meanwhile.
        if searches[place]?.id == search.id {
            searches[place] = nil
            kept[place] = result.isCertain ? result.install : nil
        }
        if let install = result.install {
            return .success(install)
        }
        return .failure(result.isCertain ? .missing : .shellSilent)
    }

    /// The model Claude Code uses when none is named, by the list it gives. It is asked only when no list was read yet.
    func defaultModel(of install: CLIInstall) async -> String? {
        if let defaultModel {
            return defaultModel
        }
        let task = asking ?? Task { await ClaudeCatalogReader.defaultModel(install) }
        asking = task
        let model = await task.value
        asking = nil
        if defaultModel == nil {
            defaultModel = model
        }
        return defaultModel
    }

    func forgetDefaultModel() {
        defaultModel = nil
    }

    /// Takes the default model from a list that was read. One kept from an earlier launch only counts until there is a newer one.
    public func note(_ catalog: CLICatalog, of tool: CLITool, isNew: Bool) {
        guard tool == .claude, isNew || defaultModel == nil, let model = catalog.models.first(where: \.isDefault) else {
            return
        }
        defaultModel = model.id
    }
}
