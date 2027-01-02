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
    /// Plugins whose typed keys the Keychain didn't take. They are kept until it does, or Tact quits.
    private(set) var keysRefused: Set<UUID> = []
    /// Told how a plugin was before it was changed, tested or deleted: summaries may be asked of it or wait for it.
    @ObservationIgnored var onChange: ((Plugin) -> Void)?
    /// The user's own Codex and Claude Code, for the plugins that run them.
    @ObservationIgnored private let codex = CLIInfo(.codex)
    @ObservationIgnored private let claude = CLIInfo(.claude)
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let secrets: any PluginSecrets
    @ObservationIgnored private var typedKeys = TypedKeys()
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

    /// The header values, by header name, with what was typed and isn't saved yet; nil when the Keychain can't be read.
    /// That can ask the user and take a while, so a view keeps them and never reads them while it is drawn.
    func keys(of plugin: Plugin) -> [String: String]? {
        (try? secrets.keys(of: plugin)).map { typedKeys.over($0, of: plugin.id) }
    }

    /// Notes header values while they are typed. `saveKeys` saves them once the typing ends.
    func type(_ keys: [String: String], of plugin: Plugin) {
        typedKeys.type(keys, of: plugin.id)
    }

    /// Saves the header values that were typed in the Keychain and leaves the others as they are. A changed key has to
    /// pass the test again. False when nothing was saved: nothing was typed, or the Keychain refused.
    @discardableResult
    func saveKeys(of id: Plugin.ID) -> Bool {
        guard var current = library.plugins.first(where: { $0.id == id }) else {
            // A field writes once more as it goes away with its plugin.
            typedKeys.forget(id)
            return false
        }
        switch typedKeys.save(of: id, in: secrets) {
        case nil:
            return false
        case .refused:
            keysRefused.insert(id)
            return false
        case .unchanged:
            keysRefused.remove(id)
            return true
        case .saved:
            keysRefused.remove(id)
            current.testedAt = nil
            forgetTest(of: id)
            update(current)
            return true
        }
    }

    /// Saves a change to a plugin as it is now: an answer, or a field's last write, can come after a view
    /// was made.
    func change(_ id: Plugin.ID, _ edit: (inout Plugin) -> Void) {
        guard let current = library.plugins.first(where: { $0.id == id }) else {
            return
        }
        var changed = current
        edit(&changed)
        if changed != current {
            save(changed)
        }
    }

    /// Saves a change to a plugin. A change to where or how it sends means it has to pass its test again.
    /// Codex and Claude Code test themselves again at once: a model or effort is picked from a menu, so
    /// the change is whole. So does a model just chosen for an API or Ollama; a service or an address is
    /// only half of a connection.
    func save(_ plugin: Plugin) {
        var plugin = plugin
        guard let old = library.plugins.first(where: { $0.id == plugin.id }), plugin.needsTest(after: old) else {
            update(plugin)
            return
        }
        plugin.testedAt = nil
        forgetTest(of: plugin.id)
        update(plugin)
        let picked = plugin.chosenModel ?? ""
        if plugin.tool != nil || !picked.isEmpty && picked != old.chosenModel {
            test(plugin)
        }
    }

    private func update(_ plugin: Plugin) {
        guard let old = library.plugins.first(where: { $0.id == plugin.id }),
              SaveTrouble.telling({ try library.update(plugin) }) != nil else {
            return
        }
        onChange?(old)
    }

    /// Sends the made-up meeting, never a real one, and reads what comes back. A key whose field still has the
    /// keyboard is saved first. One the Keychain doesn't take would test the old one: the settings say so instead.
    func test(_ plugin: Plugin) {
        saveKeys(of: plugin.id)
        guard !keysRefused.contains(plugin.id) else {
            return
        }
        running[plugin.id]?.cancel()
        tests[plugin.id] = .running
        let id = plugin.id
        let values = PluginSample.values(.current)
        testStarted[id] = Date()
        running[id] = Task {
            let result: Result<String, PluginFailure>
            do throws(PluginFailure) {
                let keys = try secrets.keys(of: plugin)
                result = await plugin.summarize(secrets: keys, values: values, run: .test)
            } catch {
                result = .failure(error)
            }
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
            // One that worked as it is now still does: it stays in use, and the failure shows.
            if !failure.isTemporary {
                plugin.testedAt = nil
            }
        }
        update(plugin)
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
        guard SaveTrouble.telling({ try library.delete(plugin) }) != nil else {
            return
        }
        typedKeys.forget(plugin.id)
        keysRefused.remove(plugin.id)
        secrets.set([:], of: plugin.id)
        onChange?(plugin)
    }
}

extension PluginFailure {
    /// One line for the user. What the server sent stays out of it.
    @MainActor var title: String {
        switch self {
        case .invalidAddress: tr("Check the URL", "URL을 확인해 주세요")
        case .insecureAddress: tr("The URL must start with https://", "https://로 시작하는 URL만 사용할 수 있어요")
        case .invalidBody: tr("Request body isn't valid JSON", "요청 본문이 올바른 JSON 형식이 아니에요")
        case .invalidResultPath: tr("Invalid response path", "지정한 응답 경로를 읽을 수 없어요")
        case .refused: tr("API key was rejected", "API 키가 올바르지 않아요")
        case .forbidden: tr("Access was refused. Check the key's permissions.", "접근이 거부됐어요. API 키의 권한을 확인해 주세요.")
        case .notFound: tr("URL not found (404)", "URL을 찾을 수 없어요 (404)")
        case .status(let code, _): tr("Server returned an error (\(code))", "서버 오류가 발생했어요 (\(code))")
        case .redirected: tr("Blocked redirect to another server", "다른 서버로 리디렉션되어 중단했어요")
        case .timedOut: tr("Timed out after 30 seconds", "30초 동안 응답이 없어요")
        case .network, .offline: tr("Couldn't connect", "연결하지 못했어요")
        case .interrupted: ModelFailure.cutOff.title
        case .noSummary: tr("Response received, but no summary found", "응답에서 요약 내용을 찾지 못했어요")
        case .invalidAppID: tr("Check the app ID", "앱 ID를 확인해 주세요")
        case .invalidAgentEmail: tr("Enter the account email", "계정 이메일을 입력해 주세요")
        case .invalidInputs: tr("App doesn't accept these variable names", "앱에서 지원하지 않는 변수 이름이에요")
        case .cli(let tool, let failure): failure.title(tool)
        case .model(let failure): failure.title
        case .keysUnreadable: tr("Couldn't read the key from Keychain.", "키체인에서 키를 읽지 못했어요.")
        case .notSaved: tr("Couldn’t save the summary. Check your free space.", "요약을 저장하지 못했어요. 저장 공간을 확인해 주세요.")
        case .said(let failure, _): failure.title
        }
    }

    /// More to show under the line: the system's own words, the start of the answer, or the service's word for how it ended.
    @MainActor var detail: String? {
        switch self {
        case .network(let message), .offline(let message): message
        case .noSummary(let answer), .status(_, let answer), .invalidInputs(let answer), .said(_, let answer), .interrupted(let answer):
            answer.isEmpty ? nil : answer
        case .cli(let tool, let failure): failure.detail(tool)
        default: nil
        }
    }
}

extension ModelFailure {
    @MainActor var title: String {
        switch self {
        case .noModel: tr("Choose a model", "모델을 선택해 주세요")
        case .modelMissing: tr("Can't find the selected model", "선택한 모델을 찾을 수 없어요")
        case .cutOff: tr("The summary was cut off, so it wasn't saved", "요약이 중간에 끊겨서 저장하지 않았어요")
        case .tooLong: tr("Transcript exceeds this model's context limit", "이 모델이 한 번에 처리하기엔 대화 내용이 너무 길어요")
        case .declined: tr("The model declined to summarize", "모델이 요약을 거절했어요")
        case .busy: tr("Too many requests. Try again in a moment", "요청이 많아 처리하지 못했어요. 잠시 후 다시 시도해 주세요")
        case .noCredit: tr("Check your API usage limit or credit balance", "API 사용 한도나 잔액을 확인해 주세요")
        case .timedOut(let seconds) where seconds < 60: tr("Timed out after \(seconds) seconds", "\(seconds)초 동안 응답이 없어요")
        case .timedOut(let seconds):
            tr(seconds < 120 ? "Timed out after 1 minute" : "Timed out after \(seconds / 60) minutes", "\(seconds / 60)분 동안 응답이 없어요")
        case .ollamaServer: tr("Use the Ollama plugin for Ollama.", "Ollama는 Ollama 플러그인으로 연결해 주세요.")
        case .ollamaNotRunning: tr("Ollama isn't running", "Ollama가 실행 중이 아니에요")
        case .ollamaOutdated(let version): tr("Update Ollama (current: \(version))", "Ollama를 업데이트해 주세요 (현재 \(version))")
        }
    }
}

extension CLIFailure {
    @MainActor func title(_ tool: CLITool) -> String {
        let name = tool.name
        return switch self {
        case .missing: tr("Can't find \(name)", "\(name)를 찾지 못했어요")
        case .shellSilent: tr("Couldn't check for \(name)", "\(name)를 확인하지 못했어요")
        case .signedOut: tr("\(name) isn't signed in", "\(name)에 로그인되어 있지 않아요")
        case .limit: tr("\(name) usage limit reached", "\(name) 사용량 한도에 도달했어요")
        case .tooLong: tr("Transcript exceeds this model's context limit", "이 모델이 한 번에 처리하기엔 대화 내용이 너무 길어요")
        case .settings: tr("This model or effort level isn't supported", "선택한 모델 또는 추론 수준을 사용할 수 없어요")
        case .outdated: tr("Update \(name)", "\(name)를 업데이트해 주세요")
        case .timedOut(let minutes): tr("Timed out after \(minutes) minutes", "\(minutes)분 동안 응답이 없어요")
        case .failed: tr("\(name) exited with an error", "\(name) 실행 중 오류가 발생했어요")
        }
    }

    @MainActor func detail(_ tool: CLITool) -> String? {
        switch self {
        case .settings(let said), .outdated(let said), .failed(let said): said.isEmpty ? nil : said
        case .signedOut: tr("Run \(tool.signIn) in Terminal once, then try again.", "터미널에서 \(tool.signIn)으로 로그인한 뒤 다시 시도해 주세요.")
        case .missing: tr("Install \(tool.name), or choose its executable path.", "\(tool.name)를 설치하거나 실행 파일 위치를 선택해 주세요.")
        case .shellSilent: tr("Your login shell didn't respond. Try again, or choose the executable path.",
                              "로그인 셸이 응답하지 않았어요. 다시 시도하거나 실행 파일 위치를 선택해 주세요.")
        case .limit, .tooLong, .timedOut: nil
        }
    }
}
