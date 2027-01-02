import Foundation
import Observation
import TactCore

/// What Tact knows about the user's own Codex or Claude Code: where it is, its version, whether it is
/// signed in and the models it offers. The models are kept between launches, so the menus fill at once;
/// they are read again once a launch, and when the user asks.
@MainActor
@Observable
final class CLIInfo {
    let tool: CLITool
    private(set) var install: CLIInstall?
    /// Looking for it now.
    private(set) var finding = false
    /// A search has ended, found or not.
    private(set) var searched = false
    private(set) var catalog: CLICatalog?
    /// Asking it for its models now.
    private(set) var reading = false
    /// Why the models couldn't be read the last time, or why it isn't known whether the tool is here.
    private(set) var readFailure: PluginFailure?
    /// The file the last search was for; nil for a search on its own.
    @ObservationIgnored private var searchedFor: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var work: Task<Void, Never>?

    /// "codexCatalog".
    private var catalogKey: String { "\(tool.rawValue)Catalog" }

    init(_ tool: CLITool, defaults: UserDefaults = .standard) {
        self.tool = tool
        self.defaults = defaults
        if let data = defaults.data(forKey: catalogKey) {
            catalog = try? JSONDecoder().decode(CLICatalog.self, from: data)
        }
        if let kept = catalog {
            Task { await CLIInstalls.shared.note(kept, of: tool, isNew: false) }
        }
    }

    /// Finds it and reads its models: once a launch for the same file, or again when `force`.
    func refresh(preferred: String?, force: Bool = false) {
        guard force || !searched || searchedFor != preferred else {
            return
        }
        work?.cancel()
        finding = true
        // The one just cancelled can have been reading, and says nothing more.
        reading = false
        readFailure = nil
        work = Task {
            let search = await CLIInstalls.shared.install(of: tool, preferred: preferred, again: force)
            var located = try? search.get()
            if let place = located {
                located?.version = await CLILocator.version(of: place)
            }
            guard !Task.isCancelled else {
                return
            }
            install = located
            finding = false
            searched = true
            searchedFor = preferred
            guard let found = located else {
                if case .failure(let failure) = search, failure != .missing {
                    readFailure = .cli(tool, failure)
                }
                return
            }
            reading = true
            let result = await tool.readCatalog(found)
            guard !Task.isCancelled else {
                return
            }
            reading = false
            switch result {
            case .success(let read):
                catalog = read
                readFailure = nil
                if let data = try? JSONEncoder().encode(read) {
                    defaults.set(data, forKey: catalogKey)
                }
                await CLIInstalls.shared.note(read, of: tool, isNew: true)
            case .failure(let failure):
                readFailure = failure
            }
        }
    }
}
