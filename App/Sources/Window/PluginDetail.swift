import DesignSystem
import SwiftUI
import TactCore

/// One plugin: where it connects, what it sends, and at the bottom the test it has to pass before it
/// can make summaries.
struct PluginDetail: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    /// The plugin whose test result shows over the page.
    @Binding var result: UUID?
    @State private var renaming = false
    @State private var confirmingDelete = false
    /// What would be sent shows under the body.
    @State private var previewing = false
    /// Too narrow for a name beside its field.
    @State private var narrow = false
    @State private var inserter = ValueInserter()
    /// The cursor is in the text to send, or in the body around it.
    @State private var typingText = false
    @State private var typingBody = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                header
            }
            if confirmingDelete {
                InlineConfirm(question: tr("Delete this plugin? Saved keys will be deleted too.", "이 플러그인을 삭제할까요? 저장된 키도 함께 삭제돼요."),
                              cancel: { confirmingDelete = false }, confirm: { runner.delete(plugin) })
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch plugin.kind {
                    case .model:
                        ModelSettings(plugin: plugin)
                        text
                    case .ollama:
                        OllamaSettings(plugin: plugin)
                        extraRequests
                    case .api:
                        PluginAddress(plugin: plugin)
                        text
                        shape
                    case .codex:
                        CLISettings(tool: .codex, plugin: plugin)
                        text
                    case .claude:
                        CLISettings(tool: .claude, plugin: plugin)
                        text
                    case .alli:
                        AlliSettings(plugin: plugin)
                        text
                    }
                }
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            Hairline()
            PluginTestBar(plugin: plugin, result: $result)
        }
        .animation(Motion.expand, value: confirmingDelete)
        .animation(Motion.expand, value: previewing)
        .onRequest([.rename, .delete]) { command in
            if command == .rename {
                renaming = true
            } else {
                confirmingDelete = true
            }
        }
        .onChange(of: renaming) { _, now in
            if now {
                confirmingDelete = false
            }
        }
    }

    // MARK: Header

    /// Mark, name, its switch, and the buttons.
    private var header: some View {
        HStack(spacing: 6) {
            PluginMark(name: plugin.name, kind: plugin.kind, size: Metrics.titleAvatar)
                .padding(.trailing, 6)
            EditableTitle(name: plugin.name, size: TextRole.title.size, editing: $renaming) { name in
                change { $0.name = name }
            }
            .layoutPriority(1)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                buttons
                    .opacity(confirmingDelete ? 0.5 : 1)
                    .fadesIn()
            }
        }
        .frame(minHeight: 28)
    }

    /// The switch stays in sight, as it shows whether the plugin is in use. Change name and Delete are
    /// quiet icons, like a transcript's ⋯.
    private var buttons: some View {
        HStack(spacing: 4) {
            useSwitch
                .padding(.trailing, 6)
            ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", kind: .quiet, iconOnly: true) { renaming = true }
            ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .quiet, iconOnly: true) {
                confirmingDelete = true
            }
        }
        .fixedSize()
    }

    /// Off and out of reach until the connection has passed its test.
    private var useSwitch: some View {
        let tested = plugin.testedAt != nil
        return Toggle(tr("Use for summaries", "요약에 사용"), isOn: Binding(
            get: { plugin.isReady },
            set: { on in change { $0.isOn = on } }))
            .toggleStyle(PlainSwitch())
            .disabled(!tested)
            .opacity(tested ? 1 : 0.6)
            .help(tested ? tr("Use for summaries", "요약에 사용") : tr("Must pass the test before enabling", "테스트를 통과해야 활성화할 수 있어요"))
    }

    private func change(_ edit: (inout Plugin) -> Void) {
        var changed = plugin
        edit(&changed)
        runner.save(changed)
    }

    private func part<Value>(_ path: WritableKeyPath<APIConnection, Value>) -> Binding<Value> {
        Binding(get: { plugin.connection[keyPath: path] }, set: { value in change { $0.connection[keyPath: path] = value } })
    }

    // MARK: What is sent

    private func textEditor(label: String? = nil, hasValues: Bool = true) -> some View {
        ValueTextEditor(stored: Binding(get: { plugin.text }, set: { text in change { $0.text = text } }), hasValues: hasValues,
                        language: .current, inserter: inserter, focused: $typingText, label: label)
            .frame(height: 132)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focusRing(typingText)
    }

    /// For Ollama, where the prompt is Tact's own: it comes in parts that belong together.
    private var extraRequests: some View {
        DetailSection(title: tr("Extra requests", "추가 요청")) {
            VStack(alignment: .leading, spacing: Space.small) {
                textEditor(label: tr("Extra requests", "추가 요청"), hasValues: false)
                Text(tr("Tact uses its own built-in prompt. If you want something more, add it here.",
                        "Tact에 내장된 프롬프트로 요약해요. 더 원하는 점이 있으면 여기에 적어 주세요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var text: some View {
        DetailSection(title: PluginTemplate.textName(.current)) {
            textEditor()
        } accessory: {
            AddMenu(title: tr("Insert value", "값 넣기")) {
                ForEach(PluginValue.allCases, id: \.self) { value in
                    MenuRow(value.name(.current)) { inserter.insert(value.name(.current)) }
                }
            }
        }
    }

    private var shape: some View {
        DetailSection(title: tr("Request & response", "요청·응답 형식")) {
            VStack(alignment: .leading, spacing: Space.small) {
                ValueTextEditor(stored: part(\.body), json: true, language: .current, focused: $typingBody)
                    .frame(height: 72)
                    .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
                    .focusRing(typingBody)
                // In a narrow window the name goes above, so the field has room for its hint.
                let row = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.tight))
                    : AnyLayout(HStackLayout(spacing: Space.medium))
                row {
                    Text(tr("Response path", "응답 경로")).textRole(.body)
                    PluginField(hint: tr("Leave blank to use the full response", "비워 두면 응답 전체를 요약으로 사용해요"), text: part(\.resultPath))
                }
                if previewing {
                    preview
                        .transition(Motion.reveal)
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 420 } action: { narrow = $0 }
        } accessory: {
            ActionButton(previewing ? tr("Hide preview", "미리 보기 닫기") : tr("Preview request", "요청 미리 보기"), kind: .quiet) {
                previewing.toggle()
            }
            // Its words change at once: fading one title into the other shows both for a moment.
            .transaction { $0.animation = nil }
        }
    }

    /// The request as it would go out for the made-up meeting, with the keys hidden.
    private var preview: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Text(tr("Filled with the sample meeting used for testing", "테스트용 샘플 회의가 채워진 상태예요"))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
            Text(previewText)
                .font(.system(size: TextRole.secondary.size, design: .monospaced))
                .foregroundStyle(Palette.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.medium)
                .background(Palette.faint, in: RoundedRectangle(cornerRadius: Radius.control))
        }
    }

    private var previewText: String {
        guard let keys = runner.keys(of: plugin) else {
            return PluginFailure.keysUnreadable.title
        }
        let hidden = keys.mapValues { _ in "••••••••" }
        switch PluginClient.request(plugin.connection, secrets: hidden, values: PluginSample.values(.current), timeout: PluginClient.testTimeout) {
        case .failure(let failure):
            return failure.title
        case .success(let request):
            var lines = ["\(request.httpMethod ?? "") \(request.url?.absoluteString ?? "")"]
            for (name, value) in (request.allHTTPHeaderFields ?? [:]).sorted(by: { $0.key < $1.key }) {
                lines.append("\(name): \(value)")
            }
            lines.append("")
            lines.append(String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")
            return lines.joined(separator: "\n")
        }
    }
}

/// A one-line field in a plugin's settings, in a fixed-width font: an address, a header, a place in JSON.
struct PluginField: View {
    let hint: String
    @Binding var text: String
    /// The typing ended: Return, or a click elsewhere.
    var onEnd: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        TextField(hint: hint, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: TextRole.secondary.size, design: .monospaced))
            .autocorrectionDisabled()
            .focused($focused)
            // Return ends the typing, as a click elsewhere does.
            .onSubmit { focused = false }
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focusRing(focused)
            .accessibilityLabel(hint)
            .onChange(of: focused) { _, now in
                if !now {
                    onEnd()
                }
            }
    }
}

/// A line of a plugin's connection: what it is, in a column of its own, and its value.
struct PluginRow<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: Space.medium) {
            Text(label).textRole(.body).foregroundStyle(Palette.secondary).frame(width: 92, alignment: .leading)
            content
        }
    }
}

/// What a list in a row waits for, or why there can't be one, at the row's end. On two lines where the row is narrow.
struct PluginRowHint: View {
    let text: String
    var warning = false

    var body: some View {
        Text(text)
            .textRole(.small)
            .foregroundStyle(warning ? Palette.warning : Palette.secondary)
            .multilineTextAlignment(.trailing)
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

/// Where a plugin sends: the method, the whole address, and its headers. A header's value is a key,
/// so it is typed hidden and kept in the Keychain.
private struct PluginAddress: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    @State private var rows: [Row] = []
    @State private var loaded = false
    /// The fields show what the Keychain has.
    @State private var keysRead = true
    /// The Keychain took the keys.
    @State private var keysSaved = true
    /// The header whose key is being typed.
    @FocusState private var typingKey: UUID?

    struct Row: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var value: String
    }

    var body: some View {
        DetailSection(title: tr("Connection", "연결"), rule: false) {
            VStack(alignment: .leading, spacing: Space.small) {
                HStack(spacing: Space.small) {
                    PopUpValue(label: tr("Method", "방식"), value: plugin.connection.method.rawValue, width: 120, trailing: false) {
                        ForEach(APIConnection.Method.allCases, id: \.self) { method in
                            MenuRow(method.rawValue, trailing: method == plugin.connection.method ? "checkmark" : nil) {
                                change { $0.method = method }
                            }
                        }
                    }
                    PluginField(hint: tr("URL starting with https://", "https://로 시작하는 URL"), text: Binding(
                        get: { plugin.connection.url },
                        set: { url in change { $0.url = url } }))
                }
                // By id, not by binding: a row's fields must not write into a row that was just removed.
                ForEach(rows) { row in
                    line(row.id)
                        .transition(Motion.reveal)
                }
                if !keysSaved {
                    Text(tr("Couldn't save the key to Keychain.", "키체인에 키를 저장하지 못했어요."))
                        .textRole(.small)
                        .foregroundStyle(Palette.warning)
                }
            }
        } accessory: {
            ActionButton(tr("Add header", "헤더 추가"), systemImage: "plus") { rows.append(Row(name: "", value: "")) }
        }
        .animation(Motion.row, value: rows.map(\.id))
        .onAppear(perform: load)
        .onChange(of: rows) { _, rows in
            if loaded {
                write(rows)
            }
        }
    }

    private func line(_ id: UUID) -> some View {
        HStack(spacing: Space.small) {
            PluginField(hint: tr("Header name", "헤더 이름"), text: side(\.name, of: id))
                // Half the row in a narrow window, so the value's mark keeps its room.
                .frame(maxWidth: 180)
            HStack(spacing: Space.small) {
                SecureField("", text: side(\.value, of: id), prompt: Text(tr("Value", "값")).foregroundStyle(Palette.secondary))
                    .textFieldStyle(.plain)
                    .textRole(.secondary)
                    .focused($typingKey, equals: id)
                    .onSubmit { typingKey = nil }
                    .accessibilityLabel(tr("Value", "값"))
                HStack(spacing: 4) {
                    Image(systemName: "lock")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(tr("Keychain", "키체인")).textRole(.small).fixedSize()
                }
                .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focusRing(typingKey == id)
            RemoveButton(tr("Remove", "제거")) { rows.removeAll { $0.id == id } }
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

    private func change(_ edit: (inout APIConnection) -> Void) {
        var changed = plugin
        edit(&changed.connection)
        runner.save(changed)
    }

    private func load() {
        let keys = runner.keys(of: plugin)
        keysRead = keys != nil
        rows = plugin.connection.headers.map { Row(name: $0, value: keys?[$0.trimmingCharacters(in: .whitespaces)] ?? "") }
        // The rows just set are what is saved already.
        Task { loaded = true }
    }

    /// The names go with the plugin; the values go to the Keychain, by name.
    private func write(_ rows: [Row]) {
        let names = rows.map(\.name)
        if names != plugin.connection.headers {
            change { $0.headers = names }
        }
        let keys = Dictionary(rows.map { ($0.name.trimmingCharacters(in: .whitespaces), $0.value) }, uniquingKeysWith: { _, last in last })
        // Values that couldn't be read show as empty fields, and saving those would delete them.
        keysSaved = keysRead && runner.setKeys(keys.filter { !$0.key.isEmpty }, of: plugin)
    }
}

/// The bottom of a plugin: whether the connection has passed its test, the test itself, and the way to
/// what came back.
struct PluginTestBar: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    /// The plugin whose test result shows in the middle of the page.
    @Binding var result: UUID?

    private var test: PluginRunner.Test? { runner.tests[plugin.id] }

    /// The summary of a test that passed, or what the server said in one that failed.
    private var answer: String? {
        switch test {
        case .passed(let summary): summary
        case .failed(let failure): failure.detail
        default: nil
        }
    }

    var body: some View {
        HStack(spacing: Space.small) {
            status
            // The space gives way first, then the note.
            Spacer(minLength: Space.small)
                .layoutPriority(-1)
            if answer != nil {
                ActionButton(answerTitle, kind: .quiet) { result = plugin.id }
                    .layoutPriority(1)
            }
            if test == .running {
                // A test may take minutes with a program or a model on this Mac: it can be stopped, also with Esc.
                ActionButton(tr("Stop test", "테스트 중지"), kind: .quiet) { runner.cancelTest(of: plugin) }
                    .keyboardShortcut(.cancelAction)
            } else {
                ActionButton(tr("Test", "테스트"), kind: plugin.testedAt == nil ? .primary : .secondary) {
                    runner.test(plugin)
                }
                .layoutPriority(1)
            }
        }
        .padding(.horizontal, Metrics.inset)
        .frame(height: Metrics.band)
        // A summary shows by itself, an error's answer only when asked for; a new test puts the last one away.
        .onChange(of: test) { _, _ in
            if passed {
                result = plugin.id
            } else if result == plugin.id {
                result = nil
            }
        }
    }

    private var passed: Bool {
        if case .passed = test {
            return true
        }
        return false
    }

    private var answerTitle: String {
        passed ? tr("View summary", "요약 보기") : tr("View response", "응답 보기")
    }

    @ViewBuilder private var status: some View {
        switch test {
        case .running:
            Spinner()
            line(tr("Testing…", "테스트 중…"), note: tr("Testing with a sample meeting", "샘플 회의로 테스트하고 있어요"))
            // They can think for a minute or more: the time so far says it is still going.
            if let start = runner.testStarted[plugin.id] {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(Self.seconds(context.date.timeIntervalSince(start)))
                        .textRole(.secondary)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
            }
        case .failed(let failure):
            Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.warning)
                .accessibilityHidden(true)
            line(failure.title, note: nil, warning: true)
        case .passed, nil:
            if let testedAt = plugin.testedAt {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Palette.on)
                    .accessibilityHidden(true)
                let took = runner.testTook[plugin.id].map { " · " + tr("Took \(Self.seconds($0))", "\(Self.seconds($0)) 소요") } ?? ""
                let when = "\(AppLanguage.current.day(testedAt)) \(AppLanguage.current.time(testedAt))"
                line(tr("Test passed", "테스트 통과"), note: nil)
                whole(when + took, when)
            } else {
                Image(systemName: "circle").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
                line(tr("Not tested", "테스트 전"), note: tr("Must pass the test before generating summaries", "테스트를 통과해야 요약에 사용할 수 있어요"))
            }
        }
    }

    /// "18 s", "1 min 5 s".
    static func seconds(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded()))
        let (minutes, seconds) = (total / 60, total % 60)
        if minutes == 0 {
            return tr("\(seconds) s", "\(seconds)초")
        }
        return tr("\(minutes) min \(seconds) s", "\(minutes)분 \(seconds)초")
    }

    @ViewBuilder
    private func line(_ title: String, note: String?, warning: Bool = false) -> some View {
        Text(title)
            .textRole(.body, emphasized: true)
            .foregroundStyle(warning ? Palette.warning : Palette.text)
            // Why it failed is never cut short in a narrow window.
            .lineLimit(warning ? 3 : 1)
            .layoutPriority(1)
        if let note {
            // On one line, on two, or not at all: never cut.
            ViewThatFits(in: .horizontal) {
                self.note(note)
                self.note(note, lines: 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(idealWidth: 156, maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 0, height: 0)
            }
        }
    }

    /// A note, or its shorter form, where there is room. A narrow window leaves it out rather than cutting it.
    private func whole(_ text: String, _ shorter: String) -> some View {
        ViewThatFits(in: .horizontal) {
            note(text)
            note(shorter)
            Color.clear.frame(width: 0, height: 0)
        }
    }

    private func note(_ text: String, lines: Int = 1) -> some View {
        Text(text)
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
            .lineLimit(lines)
    }
}
