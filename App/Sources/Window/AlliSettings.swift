import DesignSystem
import SwiftUI
import TactCore

/// An Alli plugin's settings: the server, its key and the app, then the app's variables. The text
/// to send and the test bar are the ones every plugin has.
struct AlliSettings: View {
    let plugin: Plugin

    var body: some View {
        AlliConnectionSection(plugin: plugin)
        AlliVariablesSection(plugin: plugin)
    }
}

/// Where it sends: the server, the key (typed hidden, kept in the Keychain) and the app, picked from
/// the apps the key can run or typed as an id.
private struct AlliConnectionSection: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    @State private var key = ""
    @State private var loaded = false
    @State private var keySaved = true
    @FocusState private var typingKey: Bool
    /// The apps the key can run, once asked for.
    @State private var apps: [AlliApp]?
    @State private var loadingApps = false
    @State private var appsFailure: PluginFailure?
    /// The id is typed instead of picked.
    @State private var typingID = false

    private var alli: AlliConnection { plugin.alli }

    var body: some View {
        DetailSection(title: tr("Connection", "연결"), detail: alli.host.map { tr("Sends to: \($0)", "보내는 곳: \($0)") }, rule: false) {
            VStack(alignment: .leading, spacing: Space.small) {
                row(tr("Server", "서버 주소")) {
                    PluginField(hint: "https://", text: Binding(
                        get: { alli.server }, set: { server in change { $0.server = server } }))
                }
                row(tr("API key", "API 키")) { keyField }
                row(tr("Account email", "계정 이메일")) {
                    PluginField(hint: "name@company.com", text: Binding(
                        get: { alli.agentEmail }, set: { email in change { $0.agentEmail = email } }))
                }
                row(tr("App", "앱")) { appPicker }
                row(tr("History", "기록")) {
                    Text(tr("Keep in Alli's conversation history", "Alli 대화 기록에 남기기"))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.text)
                    Spacer(minLength: Space.small)
                    Toggle(tr("Keep in Alli's conversation history", "Alli 대화 기록에 남기기"), isOn: Binding(
                        get: { alli.keepsHistory }, set: { on in change { $0.keepsHistory = on } }))
                        .toggleStyle(PlainSwitch())
                }
                .frame(height: Metrics.control)
                if !keySaved {
                    Text(tr("The Keychain didn't take the key, so it isn't saved.", "키체인에 키를 저장하지 못했어요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.warning)
                }
                if !alli.agentEmail.trimmingCharacters(in: .whitespaces).isEmpty, alli.email == nil {
                    Text(tr("This isn't an email address.", "이메일 주소 모양이 아니에요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.warning)
                }
                Text(tr("The API key is in Alli's dashboard under Settings › General. "
                        + "The account email is the one you sign in to that dashboard with.",
                        "API 키는 Alli 대시보드 설정 › 일반에 있어요. 계정 이메일은 그 대시보드에 로그인하는 이메일이에요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            key = runner.keys(of: plugin)[AlliConnection.keyHeader] ?? ""
            typingID = !alli.appID.isEmpty && alli.appName.isEmpty
            Task { loaded = true }
            if !key.isEmpty {
                loadApps()
            }
        }
        .onChange(of: key) { _, key in
            guard loaded else {
                return
            }
            keySaved = runner.setKeys([AlliConnection.keyHeader: key], of: plugin)
            apps = nil
            appsFailure = nil
        }
        .onChange(of: typingKey) { _, typing in
            // The list is asked for once the key is in, not at every letter.
            if !typing, !key.isEmpty, apps == nil {
                loadApps()
            }
        }
    }

    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: Space.medium) {
            Text(label).textRole(.body).foregroundStyle(Palette.secondary).frame(width: 92, alignment: .leading)
            content()
        }
    }

    private var keyField: some View {
        HStack(spacing: Space.small) {
            SecureField("", text: $key, prompt: Text(tr("Paste the API key", "API 키 붙여넣기")).foregroundStyle(Palette.secondary))
                .textFieldStyle(.plain)
                .textRole(.secondary)
                .focused($typingKey)
                .onSubmit {
                    typingKey = false
                    loadApps()
                }
                .accessibilityLabel(tr("API key", "API 키"))
            HStack(spacing: 4) {
                Image(systemName: "lock").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                Text(tr("Keychain", "키체인")).textRole(.small)
            }
            .foregroundStyle(Palette.secondary)
        }
        .padding(.horizontal, Space.small)
        .frame(height: Metrics.control)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
        .focusRing(typingKey)
    }

    @ViewBuilder private var appPicker: some View {
        if typingID {
            PluginField(hint: tr("App ID", "앱 ID"), text: Binding(
                get: { alli.appID }, set: { id in change {
                    $0.appID = id.trimmingCharacters(in: .whitespaces)
                    $0.appName = ""
                } }))
            if !key.isEmpty {
                ActionButton(tr("Pick from the list", "목록에서 고르기"), kind: .quiet) {
                    typingID = false
                    loadApps()
                }
            }
        } else {
            PopUpValue(label: tr("App", "앱"), value: appTitle, width: 300, trailing: false) {
                appChoices
            }
            .disabled(key.isEmpty)
            .opacity(key.isEmpty ? 0.5 : 1)
            if !alli.appID.isEmpty {
                Text(alli.appID)
                    .font(.system(size: TextRole.small.size, design: .monospaced))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if key.isEmpty {
                Text(tr("Shows after the key", "키를 넣으면 보여요"))
                    .textRole(.small).foregroundStyle(Palette.secondary).lineLimit(1)
            } else if loadingApps {
                ProgressView().controlSize(.small)
            } else {
                ActionButton(tr("Refresh the list", "앱 목록 새로고침"), systemImage: "arrow.clockwise", iconOnly: true) { loadApps() }
            }
        }
    }

    private var appTitle: String {
        if !alli.appName.isEmpty {
            return alli.appName
        }
        return alli.appID.isEmpty ? tr("Choose an app", "앱 고르기") : alli.appID
    }

    @ViewBuilder private var appChoices: some View {
        if let appsFailure {
            MenuRow(appsFailure.title, muted: true) {}
                .disabled(true)
        } else if let apps, apps.isEmpty {
            MenuRow(tr("No apps for this key", "이 키로 쓸 수 있는 앱이 없어요"), muted: true) {}
                .disabled(true)
        } else if let apps {
            ForEach(apps) { app in
                MenuRow(app.name, detail: Self.typeName(app.type), trailing: app.id == alli.appID ? "checkmark" : nil) {
                    change {
                        $0.appID = app.id
                        $0.appName = app.name
                    }
                }
            }
        } else {
            MenuRow(tr("Loading…", "불러오는 중…"), muted: true) {}
                .disabled(true)
        }
        Hairline().padding(.vertical, 4)
        MenuRow(tr("Enter app ID…", "앱 ID 직접 입력…")) { typingID = true }
    }

    /// Alli's word for an app, as the app calls it.
    private static func typeName(_ type: String) -> String? {
        switch type {
        case "single_action": tr("Single action", "단일 액션")
        case "skill": tr("Skill", "스킬")
        case "": nil
        default: type
        }
    }

    /// Asks the server for the apps the key can run. Only the key goes.
    private func loadApps() {
        guard !key.isEmpty, !loadingApps else {
            return
        }
        loadingApps = true
        appsFailure = nil
        let connection = alli
        let key = key
        Task {
            let result = await AlliClient.apps(connection, key: key)
            loadingApps = false
            switch result {
            case .success(let found):
                apps = found
                // A name changed in Alli shows here too.
                if let app = found.first(where: { $0.id == alli.appID }), app.name != alli.appName {
                    change { $0.appName = app.name }
                }
            case .failure(let failure):
                apps = nil
                appsFailure = failure
            }
        }
    }

    private func change(_ edit: (inout AlliConnection) -> Void) {
        var changed = plugin
        edit(&changed.alli)
        runner.save(changed)
    }
}

/// What a run carries: the chat message, and the app's variables, each with what Tact puts in it: the
/// text to send, a value, or typed text.
private struct AlliVariablesSection: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    @State private var rows: [Row] = []
    @State private var loaded = false

    struct Row: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var value: String
    }

    var body: some View {
        DetailSection(title: tr("App variables", "앱 변수")) {
            VStack(alignment: .leading, spacing: Space.small) {
                messageLine
                ForEach(rows) { row in
                    line(row.id)
                        .transition(Motion.reveal)
                }
                Text(tr("The message goes in the app's chat; leave it empty to send none. Variables use the names the app gave them.",
                        "메시지는 앱 대화창에 들어가요. 비워 두면 보내지 않아요. 변수 이름은 앱에서 정한 대로 적어요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } accessory: {
            ActionButton(tr("Add variable", "변수 추가"), systemImage: "plus") {
                rows.append(Row(name: "", value: ""))
            }
        }
        .animation(Motion.row, value: rows.map(\.id))
        .onAppear {
            rows = plugin.alli.variables.map { Row(name: $0.name, value: $0.value) }
            Task { loaded = true }
        }
        .onChange(of: rows) { _, rows in
            guard loaded else {
                return
            }
            var changed = plugin
            changed.alli.variables = rows.map { AlliConnection.Variable(name: $0.name.trimmingCharacters(in: .whitespaces), value: $0.value) }
            runner.save(changed)
        }
    }

    /// The run's chat message. It has no name to type, so its label sits where a variable's name does.
    private var messageLine: some View {
        HStack(spacing: Space.small) {
            Text(tr("Message", "메시지"))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, Space.small)
                .frame(width: 112, height: Metrics.control, alignment: .leading)
            Image(systemName: "arrow.left")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            AlliValueField(stored: Binding(get: { plugin.alli.message }, set: { message in
                var changed = plugin
                changed.alli.message = message
                runner.save(changed)
            }), label: tr("Message", "메시지"))
            .frame(maxWidth: .infinity)
            // Lines up with the variables' ×.
            Color.clear.frame(width: 24, height: 24)
        }
    }

    private func line(_ id: UUID) -> some View {
        HStack(spacing: Space.small) {
            PluginField(hint: tr("Variable name", "변수 이름"), text: side(\.name, of: id))
                .frame(width: 112)
            Image(systemName: "arrow.left")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            AlliValueField(stored: side(\.value, of: id), label: tr("Variable value", "변수 값"))
                .frame(maxWidth: .infinity)
            RemoveButton(tr("Remove", "지우기")) { rows.removeAll { $0.id == id } }
                .disabled(rows.count == 1 && !plugin.alli.sendsChat)
                .opacity(rows.count == 1 && !plugin.alli.sendsChat ? 0.3 : 1)
        }
    }

    private func side(_ path: WritableKeyPath<Row, String>, of id: UUID) -> Binding<String> {
        Binding(
            get: { rows.first { $0.id == id }?[keyPath: path] ?? "" },
            set: { value in
                if let index = rows.firstIndex(where: { $0.id == id }) {
                    rows[index][keyPath: path] = value
                }
            })
    }
}

/// What goes in one variable: a one-line box with values, and a menu to put one in.
private struct AlliValueField: View {
    @Binding var stored: String
    /// What VoiceOver calls the box.
    let label: String
    @State private var inserter = ValueInserter()
    @State private var typing = false

    var body: some View {
        HStack(spacing: 4) {
            ValueTextEditor(stored: $stored, json: true, language: .current, inserter: inserter, focused: $typing, label: label)
                .frame(height: Metrics.control)
            AddMenu(title: tr("Value", "값"), label: tr("Insert value", "값 넣기"), iconOnly: true) {
                MenuRow(PluginTemplate.textName(.current)) { inserter.insert(PluginTemplate.textName(.current)) }
                ForEach(PluginValue.allCases, id: \.self) { value in
                    MenuRow(value.name(.current)) { inserter.insert(value.name(.current)) }
                }
            }
        }
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
        .focusRing(typing)
    }
}
