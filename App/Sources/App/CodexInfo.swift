import Foundation
import Observation
import TactCore

/// What Tact knows about the user's own Codex: where it is, its version, whether it is signed in and
/// the models it offers. The models are kept between launches, so the menus fill at once; they are
/// read again once a launch, and when the user asks.
@MainActor
@Observable
final class CodexInfo {
    private(set) var install: CodexInstall?
    /// Looking for Codex now.
    private(set) var finding = false
    /// A search has ended, found or not.
    private(set) var searched = false
    private(set) var catalog: CodexCatalog?
    /// Asking Codex for its models now.
    private(set) var reading = false
    /// Why the models couldn't be read the last time.
    private(set) var readFailure: PluginFailure?
    /// The file the last search was for; nil for a search on its own.
    @ObservationIgnored private var searchedFor: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var work: Task<Void, Never>?

    private static let catalogKey = "codexCatalog"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.catalogKey) {
            catalog = try? JSONDecoder().decode(CodexCatalog.self, from: data)
        }
    }

    /// Finds Codex and reads its models: once a launch for the same file, or again when `force`.
    func refresh(preferred: String?, force: Bool = false) {
        guard force || !searched || searchedFor != preferred else {
            return
        }
        work?.cancel()
        finding = true
        work = Task {
            let found = await CodexLocator.find(preferred: preferred)
            guard !Task.isCancelled else {
                return
            }
            install = found
            finding = false
            searched = true
            searchedFor = preferred
            guard let found else {
                return
            }
            reading = true
            let result = await CodexCatalogReader.read(found)
            guard !Task.isCancelled else {
                return
            }
            reading = false
            switch result {
            case .success(let read):
                catalog = read
                readFailure = nil
                if let data = try? JSONEncoder().encode(read) {
                    defaults.set(data, forKey: Self.catalogKey)
                }
            case .failure(let failure):
                readFailure = failure
            }
        }
    }
}
