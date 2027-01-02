import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// A Codex or Claude Code plugin's own settings: which program runs and whether it is signed in, then
/// the model and how hard it works. The models come from the program, so a new one shows without an
/// update of Tact. A change of model or effort tests the plugin again by itself.
struct CLISettings: View {
    @Environment(PluginRunner.self) private var runner
    let tool: CLITool
    let plugin: Plugin
    /// A model typed by hand, while it is being typed.
    @State private var typedModel: String?

    private var info: CLIInfo { runner.info(tool) }
    private var connection: CLIConnection { plugin[tool] }
    private var models: [CLIModel] { info.catalog?.models ?? [] }

    /// The model the summary is made with: the chosen one, or the tool's default.
    private var model: CLIModel? {
        guard let id = connection.model else {
            return info.catalog?.defaultModel
        }
        return models.first { $0.id == id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            program
            modelSection
        }
        .onAppear { info.refresh(preferred: connection.executable) }
        .animation(Motion.expand, value: typedModel != nil)
    }

    // MARK: Program

    private var program: some View {
        DetailSection(title: tool.name, rule: false) {
            VStack(alignment: .leading, spacing: Space.small) {
                VStack(spacing: 0) {
                    SettingRow(title: tr("Location", "위치"), first: true) { location }
                    // There from the start, so the rows below don't move down once it is found.
                    if info.install != nil || info.finding || !info.searched {
                        SettingRow(title: tr("Account", "계정")) { account }
                    }
                }
                if info.searched, !info.finding, info.install == nil, connection.executable != nil {
                    Text(tr("Can't find the selected \(tool.name) binary. Auto-detect it or choose another path.",
                            "지정한 위치에서 \(tool.name)를 찾을 수 없어요. 자동 감지하거나 경로를 다시 선택해 주세요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if info.searched, !info.finding, info.install == nil, let failure = info.readFailure {
                    Text(failure.detail ?? failure.title)
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if info.searched, !info.finding, info.install == nil {
                    Text(tr("Install \(tool.name), run \(tool.signIn) in Terminal, then click Detect again.",
                            "\(tool.name)를 설치하고 터미널에서 \(tool.signIn)으로 로그인한 뒤 '다시 감지'를 눌러 주세요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if info.install != nil, info.catalog?.signedIn == false {
                    HStack(spacing: Space.medium) {
                        Text(tr("Run \(tool.signIn) in Terminal, then click Detect again.",
                                "터미널에서 \(tool.signIn)으로 로그인한 뒤 '다시 감지'를 눌러 주세요."))
                            .textRole(.small)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        detectAgain.disabled(info.finding || info.reading)
                    }
                }
            }
        } accessory: {
            Text(tr("Sends to: \(tool.company) (your \(tool.name) account)", "전송 대상: \(tool.company) (내 \(tool.name) 계정)"))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
        }
    }

    @ViewBuilder private var location: some View {
        if info.finding {
            Spinner()
            Text(tr("Detecting…", "감지 중…")).textRole(.secondary).foregroundStyle(Palette.secondary)
        } else if let install = info.install {
            // On one line while the path keeps a readable width; else the buttons go under it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.small) {
                    path(install)
                    foundNote(install)
                    autoDetect
                    change
                }
                HStack(spacing: Space.small) {
                    path(install).frame(minWidth: 60, idealWidth: 60, maxWidth: .infinity, alignment: .leading)
                    foundNote(install)
                    autoDetect
                    change
                }
                VStack(alignment: .leading, spacing: Space.small) {
                    HStack(spacing: Space.small) {
                        path(install)
                        foundNote(install)
                    }
                    HStack(spacing: Space.small) {
                        change
                        autoDetect
                    }
                }
            }
        } else {
            // Short, so the buttons beside it fit the narrowest window; the line below says what to do.
            Text(tr("Not found", "감지되지 않음"))
                .textRole(.secondary)
                .foregroundStyle(Palette.warning)
                .lineLimit(1)
                .fixedSize()
            // A chosen program that is gone (moved, or a new Node version under nvm) is not found again by
            // looking in the same place: going back to finding it by itself is the way out.
            if connection.executable != nil {
                ActionButton(tr("Auto-detect", "자동 감지")) { choose(nil) }
            } else {
                detectAgain
            }
            ActionButton(tr("Choose…", "직접 선택…"), kind: .quiet) { pickFile() }
        }
    }

    private var detectAgain: some View {
        ActionButton(tr("Detect again", "다시 감지")) {
            info.refresh(preferred: connection.executable, force: true)
        }
    }

    private func path(_ install: CLIInstall) -> some View {
        Text(Self.shortPath(install.executable.path))
            .font(.system(size: TextRole.small.size, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.middle)
            .help(install.executable.path)
    }

    private func foundNote(_ install: CLIInstall) -> some View {
        Text(howFound(install))
            .textRole(.small)
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder private var autoDetect: some View {
        if connection.executable != nil {
            ActionButton(tr("Auto-detect", "자동 감지"), kind: .quiet) { choose(nil) }
        }
    }

    private var change: some View {
        ActionButton(tr("Change…", "변경…")) { pickFile() }
    }

    private func howFound(_ install: CLIInstall) -> String {
        let how = connection.executable == nil ? tr("Auto-detected", "자동 감지됨") : tr("Custom path", "직접 선택")
        return install.version.map { "\(how) · \($0)" } ?? how
    }

    @ViewBuilder private var account: some View {
        if let catalog = info.catalog {
            if catalog.signedIn {
                let plan = catalog.plan.map { " · " + $0.capitalized } ?? ""
                Text(signedIn(catalog) + plan).textRole(.secondary)
            } else {
                Text(tr("Not signed in", "로그인되어 있지 않아요")).textRole(.secondary).foregroundStyle(Palette.warning)
            }
        } else if info.reading || info.finding || !info.searched {
            Spinner()
        } else if let failure = info.readFailure {
            Text(failure.title).textRole(.secondary).foregroundStyle(Palette.warning).lineLimit(1)
        }
    }

    /// With which account. Claude Code can also be signed in with a key or a cloud provider, without a plan.
    private func signedIn(_ catalog: CLICatalog) -> String {
        switch tool {
        case .codex: tr("Signed in with ChatGPT", "ChatGPT 계정으로 로그인됨")
        case .claude where catalog.plan != nil: tr("Signed in with Claude", "Claude 계정으로 로그인됨")
        case .claude: tr("Signed in", "로그인됨")
        }
    }

    // MARK: Model and effort

    private var modelSection: some View {
        DetailSection(title: tr("Summarizing", "요약 설정")) {
            VStack(alignment: .leading, spacing: Space.small) {
                VStack(spacing: 0) {
                    SettingRow(title: tr("Model", "모델"), first: true) { modelMenu }
                    if typedModel != nil {
                        typedModelRow
                            .transition(Motion.reveal)
                    }
                    SettingRow(title: tr("Reasoning effort", "추론 수준")) { effortMenu }
                }
                // Without an older list, the account's row says it, and without the program, the line under its place.
                if info.catalog != nil, info.install != nil, let failure = info.readFailure {
                    PluginListFailure(failure: failure)
                }
                Text(listNote)
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } accessory: {
            HStack(spacing: Space.small) {
                if info.reading {
                    Spinner()
                }
                ActionButton(tr("Refresh list", "목록 새로고침"), systemImage: "arrow.clockwise", kind: .quiet) {
                    info.refresh(preferred: connection.executable, force: true)
                }
                .disabled(info.finding || info.reading)
            }
        }
    }

    /// Where the models come from, and what of the user's own setup a summary leaves out.
    private var listNote: String {
        switch tool {
        case .codex:
            tr("Models are loaded from your Codex installation. Summaries ignore ~/.codex/config.toml.",
               "모델 목록은 설치된 Codex에서 불러오며, 요약 시 ~/.codex/config.toml 설정은 적용되지 않아요.")
        case .claude:
            tr("Models are loaded from your Claude Code installation. Summaries ignore CLAUDE.md, hooks, and MCP servers.",
               "모델 목록은 설치된 Claude Code에서 불러오며, 요약 시 CLAUDE.md, 훅, MCP 서버는 사용하지 않아요.")
        }
    }

    private var defaultTitle: String { tr("\(tool.name) default", "\(tool.name) 기본값") }

    private var modelTitle: String {
        guard let id = connection.model else {
            let standard = info.catalog?.defaultModel?.name
            return defaultTitle + (standard.map { " · \($0)" } ?? "")
        }
        return models.first { $0.id == id }?.name ?? id
    }

    private var modelMenu: some View {
        let chosen = connection.model
        return PopUpValue(label: tr("Model", "모델"), value: modelTitle, width: 280, scrolls: true) {
            MenuRow(defaultTitle, detail: info.catalog?.defaultModel?.name,
                    trailing: chosen == nil ? "checkmark" : nil) { setModel(nil) }
            MenuDivider()
            ForEach(models) { model in
                MenuRow(model.name, detail: model.isDefault ? tr("Default", "기본") : nil,
                        trailing: model.id == chosen ? "checkmark" : nil) { setModel(model.id) }
            }
            // Typed by hand, or a model no longer listed.
            if let chosen, !models.contains(where: { $0.id == chosen }) {
                MenuRow(chosen, detail: tr("Custom", "직접 입력"), trailing: "checkmark") {}
            }
            MenuDivider()
            MenuRow(tr("Enter model ID…", "모델명 직접 입력…")) { typedModel = chosen ?? "" }
        }
    }

    /// A model's name as the tool knows it, for one the list doesn't have yet.
    private var typedModelRow: some View {
        HStack(spacing: Space.small) {
            // The field writes its text back once more as it goes away: that must not bring it back.
            PluginField(hint: tool == .codex ? "gpt-6.2-sol" : "claude-opus-5-6", text: Binding(get: { typedModel ?? "" }, set: { text in
                if typedModel != nil {
                    typedModel = text
                }
            }))
                .onSubmit(commitTypedModel)
            ActionButton(tr("Cancel", "취소"), kind: .quiet) { typedModel = nil }
            ActionButton(tr("Use", "사용"), kind: .primary, action: commitTypedModel)
                .disabled((typedModel ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.vertical, Space.small)
    }

    private func commitTypedModel() {
        let typed = (typedModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        typedModel = nil
        if !typed.isEmpty {
            setModel(typed)
        }
    }

    /// The efforts the model takes: the tool's list, or the usual ones for a model it doesn't list.
    private var efforts: [String] {
        // Claude Code says so of a model that takes none.
        if tool == .claude, let model {
            return model.efforts.map(\.value)
        }
        let listed = model?.efforts.map(\.value) ?? []
        return listed.isEmpty ? ["low", "medium", "high", "xhigh"] : listed
    }

    private var effortTitle: String {
        guard let effort = connection.effort else {
            let standard = model?.defaultEffort.map { CLIEffort.name($0, .current) }
            return tr("Model default", "모델 기본값") + (standard.map { " · \($0)" } ?? "")
        }
        return CLIEffort.name(effort, .current)
    }

    private var effortMenu: some View {
        let chosen = connection.effort
        let efforts = self.efforts
        return PopUpValue(label: tr("Reasoning effort", "추론 수준"), value: effortTitle, width: 260, scrolls: true) {
            MenuRow(tr("Model default", "모델 기본값"), detail: model?.defaultEffort.map { CLIEffort.name($0, .current) },
                    trailing: chosen == nil ? "checkmark" : nil) { setEffort(nil) }
            MenuDivider()
            ForEach(efforts, id: \.self) { effort in
                MenuRow(CLIEffort.name(effort, .current), detail: Self.hint(effort, in: efforts),
                        trailing: effort == chosen ? "checkmark" : nil) { setEffort(effort) }
            }
        }
    }

    /// What the two ends of the list cost: the rest is in between.
    private static func hint(_ effort: String, in efforts: [String]) -> String? {
        guard efforts.count > 2 else {
            return nil
        }
        if effort == efforts.first {
            return tr("Faster, lower usage", "빠름 · 사용량 적음")
        }
        if effort == efforts.last {
            return tr("Slower, higher usage", "느림 · 사용량 많음")
        }
        return nil
    }

    // MARK: Changes

    private func change(_ edit: (inout CLIConnection) -> Void) {
        var changed = plugin
        edit(&changed[tool])
        runner.save(changed)
    }

    /// Another model may not take the effort that was picked: then it goes back to the model's own.
    private func setModel(_ id: String?) {
        let next = id.flatMap { id in models.first { $0.id == id } } ?? (id == nil ? info.catalog?.defaultModel : nil)
        change { connection in
            connection.model = id
            let known = next.map { tool == .claude || !$0.efforts.isEmpty } ?? false
            if let effort = connection.effort, let next, known, !next.efforts.contains(where: { $0.value == effort }) {
                connection.effort = nil
            }
        }
    }

    private func setEffort(_ effort: String?) {
        change { $0.effort = effort }
    }

    private func choose(_ path: String?) {
        change { $0.executable = path }
        info.refresh(preferred: path, force: true)
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // nvm keeps its programs in a hidden folder.
        panel.showsHiddenFiles = true
        panel.message = tr("Choose the \(tool.command) executable", "\(tool.command) 실행 파일을 선택해 주세요")
        panel.prompt = tr("Choose", "선택")
        if let install = info.install {
            panel.directoryURL = install.executable.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        choose(url.path)
    }

    /// "~/.nvm/versions/node/v24.11.1/bin/codex".
    static func shortPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
