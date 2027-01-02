import Foundation
import os

/// The user's own Codex or Claude Code, as Tact found it: where it is and what it needs to run.
public struct CLIInstall: Sendable, Equatable {
    public var executable: URL
    /// "0.152.0", if it was asked. See `CLILocator.version`.
    public var version: String?
    /// What it runs with: Tact's own environment, with the PATH of the user's shell, so one
    /// installed with npm finds its node.
    public var environment: [String: String]

    public init(executable: URL, version: String? = nil, environment: [String: String]) {
        self.executable = executable
        self.version = version
        self.environment = environment
    }
}

/// Finds a command line tool. An app opened from the Finder doesn't get the PATH a terminal has, so Tact asks the
/// user's login shell, then looks in the places installers put it.
public enum CLILocator {
    /// Where Homebrew, npm, nvm, bun, volta and the tools' own installers put it, beyond the shell's PATH.
    static func usualFolders(home: String) -> [String] {
        nvmFolders(home: home) + [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.codex/bin",
            "\(home)/.claude/local",
            "/Applications/Codex.app/Contents/Resources",
        ]
    }

    /// nvm's node versions, newest first: a global npm install lands in the one that was active.
    static func nvmFolders(home: String) -> [String] {
        let versions = "\(home)/.nvm/versions/node"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: versions)) ?? []
        return names.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(versions)/\($0)/bin" }
    }

    /// Finds `tool`: at `preferred` if the user chose a file, else on the shell's PATH or in a usual
    /// place. `CLIInstalls` keeps what it finds.
    static func find(_ tool: CLITool, preferred: String?) async -> CLISearch {
        let chosen = preferred.map { ($0 as NSString).expandingTildeInPath }
        let fileManager = FileManager.default
        if let chosen, !fileManager.isExecutableFile(atPath: chosen) {
            return CLISearch(install: nil, isCertain: true)
        }
        let shell = await shellPath()
        // One that refused was asked in vain and always will be: then the usual places are all there is.
        let isCertain = shell != .silent
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var base = ProcessInfo.processInfo.environment
        let path = searchPath(shell: shell.folders, inherited: base["PATH"], home: home)
        base["PATH"] = path.joined(separator: ":")
        let candidates = chosen.map { [$0] } ?? path.map { ($0 as NSString).appendingPathComponent(tool.command) }
        guard let found = candidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) else {
            return CLISearch(install: nil, isCertain: isCertain)
        }
        let executable = URL(fileURLWithPath: found)
        // One from npm can be a node script: node is beside it, so its folder goes first.
        let folder = executable.resolvingSymlinksInPath().deletingLastPathComponent().path
        let ownFolder = executable.deletingLastPathComponent().path
        base["PATH"] = ([ownFolder, folder] + path).uniqued().joined(separator: ":")
        return CLISearch(install: CLIInstall(executable: executable, environment: base), isCertain: isCertain)
    }

    /// The shell's PATH first, then what Tact was given, then the usual places, each once.
    static func searchPath(shell: [String], inherited: String?, home: String) -> [String] {
        let given = inherited?.split(separator: ":").map(String.init) ?? []
        return (shell + given + usualFolders(home: home) + ["/usr/bin", "/bin"]).filter { !$0.isEmpty }.uniqued()
    }

    /// What the user's login shell said when it was asked for its PATH.
    enum ShellAnswer: Equatable {
        case path([String])
        /// It ended without saying it: it doesn't take the question.
        case refused
        /// It didn't end in time.
        case silent

        var folders: [String] {
            if case .path(let folders) = self { folders } else { [] }
        }
    }

    /// The PATH of the user's login shell. A shell set up to print things on start is fine: the answer
    /// is read between two marks. It gets a few seconds: a shell that waits for something at its start gives no
    /// other sign of that.
    static func shellPath(of shell: String? = ProcessInfo.processInfo.environment["SHELL"], timeout: TimeInterval = 5) async -> ShellAnswer {
        let shell = shell.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let mark = "__TACT_PATH__"
        let question = "printf '\(mark)%s\(mark)' \"$PATH\""
        switch await run(URL(fileURLWithPath: shell), shellFlags(shell) + [question],
                         environment: ProcessInfo.processInfo.environment, timeout: timeout) {
        case .printed(let output):
            guard let path = parseMarked(output, mark: mark) else {
                return .refused
            }
            return .path(path.split(separator: ":").map(String.init))
        case .failed: return .refused
        case .silent: return .silent
        }
    }

    /// As a login shell, so it reads all of its startup files. csh and tcsh take `-l` only when it is their only flag.
    static func shellFlags(_ shell: String) -> [String] {
        let name = (shell as NSString).lastPathComponent
        return ["csh", "tcsh"].contains(name) ? ["-i", "-c"] : ["-l", "-i", "-c"]
    }

    static func parseMarked(_ output: String, mark: String) -> String? {
        let parts = output.components(separatedBy: mark)
        return parts.count >= 3 ? parts[1] : nil
    }

    /// "codex-cli 0.152.0" gives "0.152.0", and "2.1.357 (Claude Code)" gives "2.1.357".
    static func parseVersion(_ output: String) -> String? {
        output.split(whereSeparator: \.isWhitespace).last { $0.first?.isNumber == true }.map(String.init)
    }

    /// What `--version` says. Only people read it: a summary doesn't need it.
    public static func version(of install: CLIInstall) async -> String? {
        guard case .printed(let output) = await run(install.executable, ["--version"], environment: install.environment, timeout: 10) else {
            return nil
        }
        return parseVersion(output)
    }

    /// How a short command ended.
    private enum Ending {
        case printed(String)
        case failed
        /// It took too long, and was stopped.
        case silent
    }

    /// Runs a short command to its end, or for as long as it may take.
    private static func run(_ executable: URL, _ arguments: [String], environment: [String: String], timeout: TimeInterval) async -> Ending {
        guard let process = try? ChildProcess(executable, arguments: arguments, environment: environment) else {
            return .failed
        }
        process.closeInput()
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled {
                timedOut.withLock { $0 = true }
                process.stop(grace: 1)
            }
        }
        var output: [String] = []
        for await line in process.lines {
            output.append(line)
        }
        let exit = await process.exit()
        timer.cancel()
        if exit.succeeded {
            return .printed(output.joined(separator: "\n"))
        }
        return timedOut.withLock { $0 } ? .silent : .failed
    }
}

extension Array where Element: Hashable {
    /// The same elements without the repeats, in their first order.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
