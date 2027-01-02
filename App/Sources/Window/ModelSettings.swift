import DesignSystem
import SwiftUI
import TactCore

extension ModelService {
    @MainActor var title: String { self == .custom ? tr("Custom URL", "URL 직접 입력") : name }
}

/// A model API plugin's settings: the service, its key and the model. The text to send and the test bar
/// are the ones every plugin has. Picking a model tests the plugin by itself.
struct ModelSettings: View {
    @Environment(Library.self) private var library
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    /// The keys of every service and server, by `keyName`.
    @State private var keys: [String: String] = [:]
    @State private var loaded = false
    /// The Keychain gave them out.
    @State private var keysRead = true
    @FocusState private var typingKey: Bool
    /// The models the key can use, once asked for.
    @State private var models: [ModelChoice]?
    /// Asks for them; nil while nothing is being asked.
    @State private var loading: Task<Void, Never>?
    @State private var failure: PluginFailure?
    /// A model typed by hand, while it is being typed.
    @State private var typedModel: String?

    /// As it is saved now: an answer or a field's last write can come after the view was made.
    private var current: Plugin { library.plugins.first { $0.id == plugin.id } ?? plugin }
    private var connection: ModelConnection { current.model }

    private var key: String { Self.trimmed(keys[connection.keyName] ?? "") }

    /// There is enough to ask for the models. A server of the user's own may need no key.
    private var canLoad: Bool {
        guard connection.service == .custom else {
            return !key.isEmpty
        }
        // Whether it has one can't be told while the Keychain can't be read.
        return connection.host != nil && (keysRead || !key.isEmpty)
    }

    var body: some View {
        DetailSection(title: tr("Connection", "연결"),
                      detail: connection.host.map { tr("Sends to: \($0)", "전송 대상: \($0)") }, rule: false) {
            VStack(alignment: .leading, spacing: Space.small) {
                PluginRow(tr("Service", "서비스")) {
                    serviceMenu
                    Spacer(minLength: 0)
                }
                if connection.service == .custom {
                    PluginRow(tr("Server", "서버 주소")) { serverField }
                        .transition(Motion.reveal)
                }
                PluginRow(tr("API key", "API 키")) { keyField }
                PluginRow(tr("Model", "모델")) { modelPicker }
                if typedModel != nil {
                    typedModelRow
                        .transition(Motion.reveal)
                }
                if let failure {
                    PluginListFailure(failure: failure)
                }
                PluginKeyTrouble(plugin: plugin, keysRead: keysRead)
                if let serviceNote {
                    Text(serviceNote)
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .animation(Motion.expand, value: typedModel != nil)
        .animation(Motion.expand, value: connection.service == .custom)
        .onAppear {
            readKeys()
            // The keys just set are what is saved already.
            Task { loaded = true }
            loadIfExpected()
        }
        .onDisappear(perform: stopLoading)
        .onChange(of: typingKey) { _, typing in
            // The key is saved and the list asked for once it is in, not at every letter.
            if !typing {
                saveKeys()
                loadIfExpected()
            }
        }
        .onLeave(saveKeys)
    }

    /// What the user should know of a service before sending it a meeting.
    private var serviceNote: String? {
        switch connection.service {
        case .gemini:
            tr("On Gemini's free tier, Google may use what you send to improve its products.",
               "Gemini 무료 등급에서는 보낸 내용이 Google 제품 개선에 사용될 수 있어요.")
        case .deepseek:
            tr("DeepSeek processes and stores data in China.", "DeepSeek는 데이터를 중국에서 처리하고 저장해요.")
        case .claude, .openai, .openrouter, .custom:
            nil
        }
    }

    // MARK: Service and key

    private var serviceMenu: some View {
        PopUpValue(label: tr("Service", "서비스"), value: connection.service.title, width: 220, trailing: false) {
            ForEach(ModelService.allCases, id: \.self) { service in
                MenuRow(service.title, trailing: service == connection.service ? "checkmark" : nil) { setService(service) }
            }
        }
    }

    private var serverField: some View {
        PluginField(hint: "https://", text: Binding(get: { connection.server }, set: { setServer($0) }), onEnd: loadIfExpected)
    }

    /// A field of its own for each key: it can write its text once more as it goes away, and that must not
    /// end up under the service or server that took its place.
    private var keyField: some View {
        let name = connection.keyName
        let hint = connection.service == .custom ? tr("Only if needed", "필요한 서버만 입력")
            : tr("Paste the API key", "API 키 붙여넣기")
        return PluginKeyField(hint: hint, key: Binding(get: { keys[name] ?? "" }, set: { setKey($0, named: name) }),
                              focused: $typingKey) { typingKey = false }
            .id(name)
    }

    /// Another service has its own key and its own models: nothing of the old one goes along.
    private func setService(_ service: ModelService) {
        guard service != connection.service else {
            return
        }
        // A key that is still being typed is the old one's.
        saveKeys()
        forgetModels()
        typedModel = nil
        change {
            $0.service = service
            $0.model = ""
            $0.modelName = ""
        }
        loadIfExpected()
    }

    private func setServer(_ server: String) {
        guard connection.service == .custom, server != connection.server else {
            return
        }
        forgetModels()
        change { $0.server = server }
    }

    private func readKeys() {
        let found = runner.keys(of: plugin)
        keysRead = found != nil
        keys = found ?? [:]
    }

    /// Saves what was typed. If the Keychain can be read by then, the fields show what else it has.
    private func saveKeys() {
        if runner.saveKeys(of: plugin.id), !keysRead {
            readKeys()
        }
    }

    /// Takes one service's or server's key beside the plugin's others.
    private func setKey(_ key: String, named name: String) {
        guard loaded, key != keys[name] ?? "" else {
            return
        }
        keys[name] = key
        runner.type([name: Self.trimmed(key)], of: plugin)
        if name == connection.keyName {
            forgetModels()
        }
    }

    // MARK: Model

    private var modelTitle: String {
        if !connection.modelName.isEmpty {
            return connection.modelName
        }
        return connection.model.isEmpty ? tr("Choose a model", "모델 선택") : connection.model
    }

    @ViewBuilder private var modelPicker: some View {
        PopUpValue(label: tr("Model", "모델"), value: modelTitle, width: 300, trailing: false, scrolls: true) {
            modelChoices
        }
        .disabled(!canLoad)
        .opacity(canLoad ? 1 : 0.5)
        .layoutPriority(1)
        Spacer(minLength: 0)
            .layoutPriority(-1)
        if let refused = connection.addressFailure {
            PluginRowHint(text: refused.title, warning: true)
        } else if !canLoad, !keysRead, connection.service != .custom || connection.host != nil {
            // The key may be there: asking for it would be wrong.
            EmptyView()
        } else if !canLoad {
            PluginRowHint(text: connection.service == .custom ? tr("Enter URL to load", "서버 주소 입력 후 표시")
                : tr("Enter API key to load", "API 키 입력 후 표시"))
        } else if loading != nil {
            Spinner()
        } else {
            ActionButton(tr("Refresh list", "목록 새로고침"), systemImage: "arrow.clockwise", iconOnly: true) { loadModels() }
        }
    }

    @ViewBuilder private var modelChoices: some View {
        let chosen = connection.model
        if let failure {
            MenuRow(failure.title, muted: true) {}
                .disabled(true)
        } else if let models, models.isEmpty {
            MenuRow(tr("No models available", "사용할 수 있는 모델이 없어요"), muted: true) {}
                .disabled(true)
        } else if let models {
            ForEach(models) { model in
                MenuRow(model.name, trailing: model.id == chosen ? "checkmark" : nil) { setModel(model.id, name: model.name) }
            }
        } else if loading != nil {
            MenuRow(tr("Loading…", "불러오는 중…"), muted: true) {}
                .disabled(true)
        } else {
            MenuRow(tr("Refresh to load the list", "새로고침하면 목록을 불러와요"), muted: true) {}
                .disabled(true)
        }
        // Typed by hand, or a model no longer listed.
        if !chosen.isEmpty, models?.contains(where: { $0.id == chosen }) != true {
            MenuRow(modelTitle, detail: connection.modelName.isEmpty ? tr("Custom", "직접 입력") : nil, trailing: "checkmark") {}
        }
        MenuDivider()
        MenuRow(tr("Enter model ID…", "모델명 직접 입력…")) { typedModel = chosen }
    }

    private var typedModelRow: some View {
        PluginRow("") {
            // The field writes its text back once more as it goes away: that must not bring it back.
            PluginField(hint: tr("Model ID", "모델명"), text: Binding(get: { typedModel ?? "" }, set: { text in
                if typedModel != nil {
                    typedModel = text
                }
            }))
                .onSubmit(commitTypedModel)
            ActionButton(tr("Cancel", "취소"), kind: .quiet) { typedModel = nil }
            ActionButton(tr("Use", "사용"), kind: .primary, action: commitTypedModel)
                .disabled(Self.trimmed(typedModel ?? "").isEmpty)
        }
    }

    private func commitTypedModel() {
        let typed = Self.trimmed(typedModel ?? "")
        typedModel = nil
        if !typed.isEmpty {
            setModel(typed, name: models?.first { $0.id == typed }?.name ?? "")
        }
    }

    private func setModel(_ id: String, name: String) {
        change {
            $0.model = id
            $0.modelName = name
        }
    }

    // MARK: The list

    /// Asks for the models without being told to, once there is enough to ask with.
    private func loadIfExpected() {
        if models == nil, loading == nil {
            loadModels()
        }
    }

    /// Asks the service for its models. Only the key goes.
    private func loadModels() {
        guard canLoad else {
            return
        }
        loading?.cancel()
        failure = nil
        let connection = connection
        let key = key
        loading = Task {
            let result = await ModelClient.models(connection, key: key)
            // Another service, server or key since: the answer is about one that is no longer there.
            guard !Task.isCancelled else {
                return
            }
            loading = nil
            switch result {
            case .success(let found):
                models = found
                // A name changed at the service shows here too.
                if let model = found.first(where: { $0.id == self.connection.model }), model.name != self.connection.modelName {
                    change { $0.modelName = model.name }
                }
            case .failure(let failure):
                models = nil
                self.failure = failure
            }
        }
    }

    private func stopLoading() {
        loading?.cancel()
        loading = nil
    }

    private func forgetModels() {
        stopLoading()
        models = nil
        failure = nil
    }

    private func change(_ edit: (inout ModelConnection) -> Void) {
        var changed = current
        edit(&changed.model)
        runner.save(changed)
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Why a list of models or apps couldn't be read, said without opening its menu.
struct PluginListFailure: View {
    let failure: PluginFailure

    var body: some View {
        Text(tr("Couldn’t load the list. \(failure.title)", "목록을 불러오지 못했어요. \(failure.title)"))
            .textRole(.small)
            .foregroundStyle(Palette.warning)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// An API key: typed hidden, with a mark that it is kept in the Keychain.
struct PluginKeyField: View {
    let hint: String
    @Binding var key: String
    let focused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: Space.small) {
            SecureField("", text: $key, prompt: Text(hint).foregroundStyle(Palette.secondary))
                .textFieldStyle(.plain)
                .textRole(.secondary)
                .focused(focused)
                .onSubmit(onSubmit)
                .accessibilityLabel(tr("API key", "API 키"))
            HStack(spacing: 4) {
                Image(systemName: "lock").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                Text(tr("Keychain", "키체인")).textRole(.small).fixedSize()
            }
            .foregroundStyle(Palette.secondary)
        }
        .padding(.horizontal, Space.small)
        .frame(height: Metrics.control)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
        .focusRing(focused.wrappedValue)
    }
}

/// That the Keychain didn't take the keys typed for a plugin, or didn't give out the ones it has.
struct PluginKeyTrouble: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    let keysRead: Bool

    private var text: String? {
        if runner.keysRefused.contains(plugin.id) {
            return tr("Couldn't save the key to Keychain.", "키체인에 키를 저장하지 못했어요.")
        }
        return keysRead ? nil : PluginFailure.keysUnreadable.title
    }

    var body: some View {
        if let text {
            Text(text)
                .textRole(.small)
                .foregroundStyle(Palette.warning)
        }
    }
}
