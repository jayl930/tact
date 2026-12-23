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
        .animation(Motion.row, value: typedModel != nil)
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
                    Text(tr("The \(tool.name) chosen for this plugin isn't there any more. Let Tact find it, or choose it again.",
                            "이 플러그인에 고른 \(tool.name)가 더 이상 없어요. 자동으로 찾거나 다시 골라 주세요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if info.searched, !info.finding, info.install == nil || info.catalog?.signedIn == false {
                    Text(tr("Install \(tool.name) and run \(tool.signIn) in Terminal once, then press Find again.",
                            "\(tool.name)를 설치하고 터미널에서 \(tool.signIn)을 한 번 한 뒤 다시 찾기를 눌러 주세요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } accessory: {
            Text(tr("Sends to: \(tool.company) (your \(tool.name) account)", "보내는 곳: \(tool.company) (내 \(tool.name) 계정)"))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
        }
    }

    @ViewBuilder private var location: some View {
        if info.finding {
            Spinner()
            Text(tr("Looking…", "찾는 중…")).textRole(.secondary).foregroundStyle(Palette.secondary)
        } else if let install = info.install {
            Text(Self.shortPath(install.executable.path))
                .font(.system(size: TextRole.small.size, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(install.executable.path)
            Text(howFound(install))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .fixedSize()
            if connection.executable != nil {
                ActionButton(tr("Find by itself", "자동으로 찾기"), kind: .quiet) { choose(nil) }
            }
            ActionButton(tr("Change…", "바꾸기…")) { pickFile() }
        } else {
            // Short, so the buttons beside it fit the narrowest window; the line below says what to do.
            Text(tr("Not found", "찾지 못함"))
                .textRole(.secondary)
                .foregroundStyle(Palette.warning)
                .lineLimit(1)
                .fixedSize()
            // A chosen program that is gone (moved, or a new Node version under nvm) is not found again by
            // looking in the same place: going back to finding it by itself is the way out.
            if connection.executable != nil {
                ActionButton(tr("Find by itself", "자동으로 찾기")) { choose(nil) }
            } else {
                ActionButton(tr("Find again", "다시 찾기")) {
                    info.refresh(preferred: nil, force: true)
                }
            }
            ActionButton(tr("Choose…", "직접 고르기…"), kind: .quiet) { pickFile() }
        }
    }

    private func howFound(_ install: CLIInstall) -> String {
        let how = connection.executable == nil ? tr("Found by itself", "자동으로 찾음") : tr("Chosen", "직접 고름")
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
                    SettingRow(title: tr("Effort", "노력")) { effortMenu }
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
            tr("The list comes from your Codex. Summaries don't use your ~/.codex/config.toml.",
               "목록은 내 Codex에서 가져와요. 요약할 때는 ~/.codex/config.toml 설정을 쓰지 않아요.")
        case .claude:
            tr("The list comes from your Claude Code. Summaries don't use your CLAUDE.md, hooks or MCP servers.",
               "목록은 내 Claude Code에서 가져와요. 요약할 때는 CLAUDE.md, 훅, MCP 서버를 쓰지 않아요.")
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
        return PopUpValue(label: tr("Model", "모델"), value: modelTitle, width: 280) {
            MenuRow(defaultTitle, detail: info.catalog?.defaultModel?.name,
                    trailing: chosen == nil ? "checkmark" : nil) { setModel(nil) }
            MenuDivider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(models) { model in
                        MenuRow(model.name, detail: model.isDefault ? tr("Default", "기본") : nil,
                                trailing: model.id == chosen ? "checkmark" : nil) { setModel(model.id) }
                    }
                    // Typed by hand, or a model no longer listed.
                    if let chosen, !models.contains(where: { $0.id == chosen }) {
                        MenuRow(chosen, detail: tr("Typed", "직접 입력"), trailing: "checkmark") {}
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 252)
            .fixedSize(horizontal: false, vertical: true)
            MenuDivider()
            MenuRow(tr("Type a model…", "직접 입력…")) { typedModel = chosen ?? "" }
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
        return PopUpValue(label: tr("Effort", "노력"), value: effortTitle, width: 260) {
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
            return tr("Fast, uses less", "빠르고 사용량 적음")
        }
        if effort == efforts.last {
            return tr("Slow, uses more", "느리고 사용량 많음")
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
        panel.message = tr("Choose the \(tool.command) program", "\(tool.command) 프로그램을 골라 주세요")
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
