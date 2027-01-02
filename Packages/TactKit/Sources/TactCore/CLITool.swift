import Foundation

/// A command line tool the user has on this Mac and signed in to, that Tact can ask for a summary.
public enum CLITool: String, Sendable, CaseIterable {
    case codex
    case claude

    public var name: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        }
    }

    /// Its program's name, as typed in Terminal.
    public var command: String { rawValue }

    /// Whose servers a transcript goes to.
    public var company: String {
        switch self {
        case .codex: "OpenAI"
        case .claude: "Anthropic"
        }
    }

    /// What the user runs in Terminal once to sign in.
    public var signIn: String {
        switch self {
        case .codex: "codex login"
        case .claude: "claude auth login"
        }
    }

    /// Asks the tool whether it is signed in and which models it offers now.
    public func readCatalog(_ install: CLIInstall) async -> Result<CLICatalog, PluginFailure> {
        switch self {
        case .codex: await CodexCatalogReader.read(install)
        case .claude: await ClaudeCatalogReader.read(install)
        }
    }
}

/// Why a command line tool gave no summary.
public enum CLIFailure: Error, Equatable, Sendable {
    /// It isn't on this Mac, or the file chosen for it doesn't run.
    case missing
    /// It wasn't found, but the user's login shell didn't say where else to look: it can still be there.
    case shellSilent
    case signedOut
    /// The account's usage is used up for now.
    case limit
    /// The meeting is longer than the model reads at once.
    case tooLong
    /// It didn't take the model or the effort. Holds what it said.
    case settings(String)
    /// It is older than what Tact asks of it. Holds what it said.
    case outdated(String)
    /// No answer within this many minutes.
    case timedOut(Int)
    /// It stopped with another error. Holds what it said.
    case failed(String)
}
