import DesignSystem
import SwiftUI
import TactCore

/// Connections to services that write summaries. The page is in the sidebar unless Settings has plugins
/// off, and offers the kinds there are until the user adds one: Tact picks no service of its own.
struct PluginsPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    @Environment(PluginRunner.self) private var runner
    /// The kinds to add are showing over the page.
    @State private var adding = false
    /// The plugin whose last test result is showing over the page.
    @State private var result: UUID?

    private var selected: Plugin? {
        library.plugins.first { $0.id == navigation.plugin } ?? library.plugins.first
    }

    var body: some View {
        content
            .overlay {
                // Only the panel fades. The page under it changes at once when a plugin is added.
                ZStack {
                    if adding {
                        AddPluginPanel(add: add) { adding = false }
                            .transition(Motion.dissolve)
                    } else if let plugin = library.plugins.first(where: { $0.id == result }) {
                        PluginTestResult(plugin: plugin) { result = nil }
                            .transition(Motion.dissolve)
                    }
                }
                .animation(Motion.menuIn, value: adding)
                .animation(Motion.menuIn, value: result)
            }
            // Also one sent just before the page came up, by Settings.
            .onRequest([.new], initial: true) { _ in
                result = nil
                adding = true
            }
            .onRequest([.previous, .next]) { command in
                if !adding {
                    navigation.plugin = rowBeside(selected?.id, in: library.plugins.map(\.id), command)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if library.plugins.isEmpty {
            FirstPlugin(add: add)
            // Gone at once when the first plugin is added, so it never shows through the list.
            .transition(.identity)
        } else {
            ListDetail {
                ListColumn(title: Page.plugins.title) {
                    addButton
                } rows: {
                    Highlight(selected?.id) { lit in
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(library.plugins) { plugin in
                                row(plugin, lit: lit)
                            }
                        }
                    }
                }
                .animation(Motion.row, value: library.plugins.map(\.id))
            } detail: {
                if let plugin = selected {
                    PluginDetail(plugin: plugin, result: $result)
                        .id(plugin.id)
                }
            }
            // A deleted plugin's place goes to the one below it.
            .onChange(of: library.plugins.map(\.id)) { old, new in
                navigation.plugin = rowAfterDeleting(navigation.plugin ?? old.first, from: old, to: new) ?? navigation.plugin
            }
            .transition(.identity)
        }
    }

    private var addButton: some View {
        ActionButton(tr("Add plugin", "플러그인 추가"), systemImage: "plus", kind: .quiet, iconOnly: true) { adding = true }
    }

    private func row(_ plugin: Plugin, lit: UUID?) -> some View {
        let on = plugin.id == lit
        return HoverRow(radius: Radius.row, selected: on) {
            navigation.plugin = plugin.id
        } content: {
            HStack(spacing: 10) {
                PluginMark(name: plugin.name, kind: plugin.kind)
                VStack(alignment: .leading, spacing: 3) {
                    RowName(plugin.name).lineLimit(1)
                    Text("\(plugin.kind.title) · \(runner.tests[plugin.id] == .running ? tr("Testing", "테스트 중") : plugin.state)")
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: Metrics.twoLineRow)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A new plugin is named after its kind until the user names it.
    private func add(_ kind: Plugin.Kind) {
        var plugin = Plugin(name: Plugin.freeName(kind.title, among: library.plugins.map(\.name)), kind: kind,
                            position: (library.plugins.map(\.position).max() ?? -1) + 1)
        plugin.text = switch kind {
        case .model: ModelConnection.standardText(.current)
        // Tact has its own prompt for it: this is only what the user wants besides.
        case .ollama: ""
        case .codex, .claude: CLIConnection.standardText(.current)
        case .alli, .api: PluginTemplate.standardText(.current)
        }
        // Its key and app are the user's to fill in; until then it sends nowhere.
        adding = false
        if SaveTrouble.telling({ try library.save(plugin) }) != nil {
            navigation.plugin = plugin.id
        }
    }
}

extension Plugin {
    /// Where it stands, in a word: it can't be used before its test, and then it is on or off.
    @MainActor var state: String {
        if testedAt == nil {
            return tr("Not tested", "테스트 전")
        }
        return isOn ? tr("In use", "사용 중") : tr("Off", "꺼짐")
    }
}

extension Plugin.Kind {
    @MainActor var title: String {
        switch self {
        case .model: tr("AI model API", "AI 모델 API")
        case .ollama: "Ollama"
        case .api: tr("API connection", "API 직접 연결")
        case .codex: CLITool.codex.name
        case .claude: CLITool.claude.name
        case .alli: "Alli"
        }
    }

    /// One line in the list of kinds to add.
    @MainActor var note: String {
        switch self {
        case .model:
            tr("Summarizes with your own API key for Claude, OpenAI, Gemini, DeepSeek, OpenRouter and others.",
               "Claude, OpenAI, Gemini, DeepSeek, OpenRouter 등의 API 키를 등록해 요약해요.")
        case .ollama:
            tr("Summarizes with a model installed in Ollama on this Mac. Experimental: slower, and may contain mistakes.",
               "이 Mac의 Ollama에 설치된 모델로 요약해요. 시험 기능이라 느리고 틀린 내용이 있을 수 있어요.")
        case .api:
            tr("Connect any summary API by configuring the URL, headers, and request body.",
               "URL, 헤더, 요청 본문을 직접 설정해 원하는 요약 API\u{2060}를 연결해요.")
        case .codex:
            tr("Summarizes using your signed-in Codex on this Mac. No API key needed.",
               "이 Mac에 로그인된 Codex로 요약해요. 별도 API 키가 필요 없어요.")
        case .claude:
            tr("Summarizes using Claude Code on this Mac. No API key needed.",
               "이 Mac에 설치된 Claude Code로 요약해요. 별도 API 키가 필요 없어요.")
        case .alli:
            tr("Summarizes with an Alli app. Enter your server URL and API key, then choose an app.",
               "Alli 앱으로 요약해요. 서버 주소와 API 키를 입력한 뒤 앱을 선택해 주세요.")
        }
    }

    var symbol: String {
        switch self {
        case .model: "key"
        case .ollama: "desktopcomputer"
        case .api: "curlybraces"
        case .codex, .claude: "terminal"
        case .alli: "sparkles"
        }
    }

    /// The service's own logo, in the asset catalog, for a kind that has one.
    var logo: String? {
        switch self {
        case .model, .ollama, .api: nil
        case .codex: "CodexLogo"
        case .claude: "ClaudeLogo"
        case .alli: "AlliLogo"
        }
    }

    /// A one-colour logo, drawn on a tile like a letter; a coloured one stands by itself.
    var logoIsGlyph: Bool { tool != nil }

    /// What a one-colour logo is drawn in: the text's colour, or the logo's own.
    var logoColor: Color { self == .claude ? Palette.claude : Palette.secondary }

    /// Where it sends a transcript, which the list of kinds says before one is added: every kind but
    /// Ollama sends it to another computer.
    @MainActor var sendsTo: String {
        switch self {
        case .model: tr("The service you choose", "선택한 서비스")
        case .ollama: tr("This Mac only", "이 Mac에서만 처리")
        case .api: tr("External server", "외부 서버")
        case .codex: CLITool.codex.company
        case .claude: CLITool.claude.company
        case .alli: tr("External server", "외부 서버")
        }
    }

    /// The mark beside where it sends: a cloud in the warning colour for what leaves the Mac, a quiet Mac
    /// for what doesn't.
    var sendsIcon: String { self == .ollama ? "laptopcomputer" : "cloud" }
    var sendsColor: Color { self == .ollama ? Palette.secondary : Palette.warning }
}

/// A plugin's mark: the first letter of its name on a rounded square, where a person has a round one.
struct PluginMark: View {
    let name: String
    /// A kind with a logo of its own shows it in place of the first letter.
    var kind: Plugin.Kind?
    var size: CGFloat = Metrics.rowAvatar

    var body: some View {
        Group {
            if let logo = kind?.logo, kind?.logoIsGlyph == false {
                Image(logo)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Group {
                    if let logo = kind?.logo {
                        Image(logo)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: (size * 0.58).rounded(), height: (size * 0.58).rounded())
                    } else {
                        Text(name.first.map { String($0).uppercased() } ?? "?")
                            .font(.system(size: (size * 0.46).rounded(), weight: .semibold))
                    }
                }
                .foregroundStyle(kind?.logoColor ?? Palette.secondary)
                .frame(width: size, height: size)
                .background(Palette.control, in: RoundedRectangle(cornerRadius: (size * 0.28).rounded(), style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The page before there is a plugin: what they are for and the kinds there are, each one press away,
/// and the way to turn all of this off.
private struct FirstPlugin: View {
    let add: (Plugin.Kind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand { PageTitle(Page.plugins.title) }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(tr("Summarize your transcripts automatically", "대화 내용을 자동으로 요약해 보세요"))
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(tr("Choose what writes your summaries. Ollama works on this Mac only; other services get transcripts once connected.",
                            "요약에 쓸 서비스를 선택해 주세요. Ollama는 이 Mac에서만 처리하고, 다른 서비스는 연결한 뒤에만 대화 내용을 전송해요."))
                        .textRole(.secondary)
                        .lineSpacing(2)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                    Hairline()
                    PluginKinds(divided: true, add: add)
                    TurnOffPlugins().padding(.top, 10).padding(.leading, -Space.medium)
                }
                .frame(maxWidth: 524, alignment: .leading)
                .padding(EdgeInsets(top: 56, leading: Metrics.inset, bottom: Space.xlarge, trailing: Metrics.inset))
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// For whoever wants no plugins: to the switch in Settings, which hides them everywhere.
struct TurnOffPlugins: View {
    @Environment(Navigation.self) private var navigation

    var body: some View {
        ActionButton(tr("Turn off plugins", "플러그인 끄기"), kind: .quiet) {
            navigation.settingsSection = .plugins
            navigation.page = .settings
        }
    }
}

/// The kinds of plugin Tact can connect, over the dimmed page. Esc, × and a click beside it close it.
private struct AddPluginPanel: View {
    let add: (Plugin.Kind) -> Void
    let close: () -> Void

    var body: some View {
        PagePanel(title: tr("Add plugin", "플러그인 추가"), close: close) { room in
            // As tall as the list, up to the room there is; then it scrolls.
            ScrollView {
                PluginKinds(add: add)
                    .padding(.horizontal, Space.standard)
                    .padding(.vertical, Space.small)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: room)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Every kind of plugin with what it does, where it sends and its Add button.
private struct PluginKinds: View {
    var divided = false
    let add: (Plugin.Kind) -> Void
    @Environment(PluginRunner.self) private var runner

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Plugin.Kind.allCases, id: \.self) { kind in
                kindRow(kind)
                    .padding(.vertical, divided ? Space.tight : 0)
                if divided {
                    Hairline()
                }
            }
        }
        // Whether Codex and Claude Code are on this Mac shows before one is added.
        .onAppear { CLITool.allCases.forEach { runner.info($0).refresh(preferred: nil) } }
    }

    /// Whether the tool is on this Mac, from the first frame: the line is there while it looks, so the panel
    /// doesn't move when the answer comes.
    private func found(_ tool: CLITool) -> some View {
        let info = runner.info(tool)
        return Group {
            if let install = info.install, !info.finding {
                Label(install.version.map { tr("Detected · \($0)", "감지됨 · \($0)") } ?? tr("Detected", "감지됨"), systemImage: "checkmark")
            } else if info.searched, !info.finding {
                Text(tr("Not found on this Mac", "이 Mac에서 감지되지 않았어요"))
            } else {
                Text(tr("Detecting…", "감지 중…"))
            }
        }
        .textRole(.small)
        .foregroundStyle(Palette.secondary)
    }

    @ViewBuilder
    private func kindIcon(_ kind: Plugin.Kind) -> some View {
        if let logo = kind.logo, !kind.logoIsGlyph {
            Image(logo)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
        } else {
            Group {
                if let logo = kind.logo {
                    Image(logo)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 13, weight: .medium))
                }
            }
            .foregroundStyle(kind.logoColor)
            .frame(width: 32, height: 32)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            .accessibilityHidden(true)
        }
    }

    private func kindRow(_ kind: Plugin.Kind) -> some View {
        HStack(spacing: Space.medium) {
            kindIcon(kind)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Space.small) {
                    Text(kind.title).textRole(.section)
                    HStack(spacing: 4) {
                        Image(systemName: kind.sendsIcon)
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(kind.sendsTo).textRole(.small)
                    }
                    .foregroundStyle(kind.sendsColor)
                }
                Text(kind.note)
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let tool = kind.tool {
                    found(tool)
                }
            }
            Spacer(minLength: Space.small)
            ActionButton(tr("Add", "추가")) { add(kind) }
                .accessibilityLabel(tr("Add \(kind.title)", "\(kind.title) 추가"))
        }
        // Closer in the panel, which has to hold all of them.
        .padding(.vertical, divided ? Space.medium : Space.small)
    }
}
