import Foundation
import Observation
import TactCore

/// Keeps plugins' keys and runs their tests. A plugin can make summaries only once the connection, as
/// it is now, has given one in a test.
@MainActor
@Observable
final class PluginRunner {
    enum Test: Equatable {
        case running
        case passed(String)
        case failed(PluginFailure)
    }

    /// The last test of each plugin since Tact opened.
    private(set) var tests: [UUID: Test] = [:]
    /// When the test that runs now started, and how long the last one that ended took.
    private(set) var testStarted: [UUID: Date] = [:]
    private(set) var testTook: [UUID: TimeInterval] = [:]
    /// The user's own Codex and Claude Code, for the plugins that run them.
    @ObservationIgnored private let codex = CLIInfo(.codex)
    @ObservationIgnored private let claude = CLIInfo(.claude)
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let secrets: any PluginSecrets
    @ObservationIgnored private var running: [UUID: Task<Void, Never>] = [:]

    init(library: Library, secrets: any PluginSecrets) {
        self.library = library
        self.secrets = secrets
    }

    func info(_ tool: CLITool) -> CLIInfo {
        switch tool {
        case .codex: codex
        case .claude: claude
        }
    }

    /// The header values, by header name.
    func keys(of plugin: Plugin) -> [String: String] {
        secrets.values(of: plugin.id)
    }

    /// Saves the header values in the Keychain. A changed key has to pass the test again. False when
    /// the Keychain refused.
    @discardableResult
    func setKeys(_ keys: [String: String], of plugin: Plugin) -> Bool {
        let keys = keys.filter { !$0.value.isEmpty }
        guard keys != secrets.values(of: plugin.id) else {
            return true
        }
        let saved = secrets.set(keys, of: plugin.id)
        if var current = library.plugins.first(where: { $0.id == plugin.id }) {
            current.testedAt = nil
            forgetTest(of: plugin.id)
            try? library.update(current)
        }
        return saved
    }

    /// Saves a change to a plugin. A change to where or how it sends means it has to pass its test again.
    /// Codex and Claude Code test themselves again at once: a model or effort is picked from a menu, so
    /// the change is whole.
    func save(_ plugin: Plugin) {
        var plugin = plugin
        guard let old = library.plugins.first(where: { $0.id == plugin.id }), plugin.needsTest(after: old) else {
            try? library.update(plugin)
            return
        }
        plugin.testedAt = nil
        forgetTest(of: plugin.id)
        try? library.update(plugin)
        if plugin.tool != nil {
            test(plugin)
        }
    }

    /// Sends the made-up meeting, never a real one, and reads what comes back.
    func test(_ plugin: Plugin) {
        running[plugin.id]?.cancel()
        tests[plugin.id] = .running
        let id = plugin.id
        let keys = secrets.values(of: id)
        let values = PluginSample.values(.current)
        testStarted[id] = Date()
        running[id] = Task {
            let result = await plugin.summarize(secrets: keys, values: values, test: true)
            if !Task.isCancelled {
                finish(id, tested: plugin, result)
            }
        }
    }

    /// Stops a test that is still waiting; the plugin stays as it was before it started.
    func cancelTest(of plugin: Plugin) {
        forgetTest(of: plugin.id)
    }

    private func finish(_ id: UUID, tested: Plugin, _ result: Result<String, PluginFailure>) {
        running[id] = nil
        testTook[id] = testStarted.removeValue(forKey: id).map { Date().timeIntervalSince($0) }
        // Changed while the test ran: the answer is about a connection that is no longer there.
        guard var plugin = library.plugins.first(where: { $0.id == id }), !plugin.needsTest(after: tested) else {
            tests[id] = nil
            return
        }
        switch result {
        case .success(let summary):
            tests[id] = .passed(summary)
            // Passing is what makes it usable, so it comes switched on.
            if plugin.testedAt == nil {
                plugin.isOn = true
            }
            plugin.testedAt = Date()
        case .failure(let failure):
            tests[id] = .failed(failure)
            plugin.testedAt = nil
        }
        try? library.update(plugin)
    }

    private func forgetTest(of id: UUID) {
        running[id]?.cancel()
        running[id] = nil
        tests[id] = nil
        testStarted[id] = nil
    }

    /// Its keys go with it.
    func delete(_ plugin: Plugin) {
        forgetTest(of: plugin.id)
        secrets.set([:], of: plugin.id)
        _ = try? library.delete(plugin)
    }
}

extension PluginFailure {
    /// One line for the user. What the server sent stays out of it.
    @MainActor var title: String {
        switch self {
        case .invalidAddress: tr("Check the address", "주소를 확인해 주세요")
        case .insecureAddress: tr("The address has to start with https", "https로 시작하는 주소만 쓸 수 있어요")
        case .invalidBody: tr("What is sent isn't JSON", "주고받는 모양이 JSON이 아니에요")
        case .invalidResultPath: tr("Can't read where the summary is", "요약이 있는 곳을 읽을 수 없어요")
        case .refused: tr("The key was refused", "키가 맞지 않아요")
        case .notFound: tr("Address not found (404)", "주소를 찾을 수 없어요 (404)")
        case .status(let code, _): tr("The server answered with an error (\(code))", "서버가 오류로 답했어요 (\(code))")
        case .redirected: tr("It sent Tact to another server, so Tact stopped", "다른 서버로 넘기려 해서 멈췄어요")
        case .timedOut: tr("No answer within 30 seconds", "30초 안에 답이 없어요")
        case .network: tr("Couldn't connect", "연결하지 못했어요")
        case .noSummary: tr("It answered, but there is no summary there", "답은 왔지만 요약 글을 못 찾았어요")
        case .invalidAppID: tr("Check the app ID", "앱 ID를 확인해 주세요")
        case .invalidAgentEmail: tr("Enter the account email", "계정 이메일을 넣어 주세요")
        case .invalidInputs: tr("The app doesn't take these variables", "앱이 받는 변수 이름이 아니에요")
        case .cli(let tool, let failure): failure.title(tool)
        }
    }

    /// More to show under the line: the system's own words, or the start of the answer.
    @MainActor var detail: String? {
        switch self {
        case .network(let message): message
        case .noSummary(let answer), .status(_, let answer), .invalidInputs(let answer): answer.isEmpty ? nil : answer
        case .cli(let tool, let failure): failure.detail(tool)
        default: nil
        }
    }
}

extension CLIFailure {
    @MainActor func title(_ tool: CLITool) -> String {
        let name = tool.name
        return switch self {
        case .missing: tr("Can't find \(name)", "\(name)를 찾지 못했어요")
        case .signedOut: tr("\(name) isn't signed in", "\(name)에 로그인되어 있지 않아요")
        case .limit: tr("\(name)'s usage limit is reached for now", "\(name) 사용량 한도에 닿았어요")
        case .tooLong: tr("The transcript is too long for this model", "회의록이 이 모델이 한 번에 읽기에 너무 길어요")
        case .settings: tr("\(name) didn't take this model or effort", "\(name)가 이 모델이나 노력을 받지 않았어요")
        case .outdated: tr("Update \(name)", "\(name)를 업데이트해 주세요")
        case .timedOut(let minutes): tr("No answer within \(minutes) minutes", "\(minutes)분 안에 답이 없어요")
        case .failed: tr("\(name) stopped with an error", "\(name)가 오류로 멈췄어요")
        }
    }

    @MainActor func detail(_ tool: CLITool) -> String? {
        switch self {
        case .settings(let said), .outdated(let said), .failed(let said): said.isEmpty ? nil : said
        case .signedOut: tr("Run \(tool.signIn) in Terminal once, then try again.", "터미널에서 \(tool.signIn)을 한 번 한 뒤 다시 해 주세요.")
        case .missing: tr("Install \(tool.name), or choose where it is.", "\(tool.name)를 설치하거나 있는 곳을 골라 주세요.")
        case .limit, .tooLong, .timedOut: nil
        }
    }
}
