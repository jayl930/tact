import DesignSystem
import SwiftUI
import TactCore

/// One plugin: where it connects, what it sends, and at the bottom the test it has to pass before it
/// can make summaries.
struct PluginDetail: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    @State private var renaming = false
    @State private var confirmingDelete = false
    /// What would be sent shows under the body.
    @State private var previewing = false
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
                InlineConfirm(question: tr("Delete this plugin? Its keys are deleted too.", "이 플러그인을 삭제할까요? 저장한 키도 함께 지워져요."),
                              cancel: { confirmingDelete = false }, confirm: { runner.delete(plugin) })
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch plugin.kind {
                    case .api:
                        PluginAddress(plugin: plugin)
                        text
                        shape
                    case .codex:
                        CodexSettings(plugin: plugin)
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
            PluginTestBar(plugin: plugin)
        }
        .animation(Motion.row, value: confirmingDelete)
        .animation(Motion.row, value: previewing)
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

    /// Mark, name, its switch, and the buttons, which shrink to icons before the name is cut.
    private var header: some View {
        HStack(spacing: 6) {
            PluginMark(name: plugin.name, size: Metrics.titleAvatar)
                .padding(.trailing, 6)
            EditableTitle(name: plugin.name, size: TextRole.title.size, editing: $renaming) { name in
                change { $0.name = name }
            }
            .layoutPriority(1)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    buttons(compact: false)
                    buttons(compact: true)
                }
                .opacity(confirmingDelete ? 0.5 : 1)
                .fadesIn()
            }
        }
        .frame(minHeight: 28)
    }

    private func buttons(compact: Bool) -> some View {
        Group {
            HStack(spacing: 6) {
                useSwitch
                    .padding(.trailing, 6)
                ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) { renaming = true }
                ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .danger, iconOnly: compact) {
                    confirmingDelete = true
                }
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
            .help(tested ? tr("Use for summaries", "요약에 사용") : tr("It has to pass the test first", "테스트를 통과해야 켤 수 있어요"))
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

    private var text: some View {
        DetailSection(title: PluginTemplate.textName(.current)) {
            ValueTextEditor(stored: Binding(get: { plugin.text }, set: { text in change { $0.text = text } }), language: .current,
                            inserter: inserter, focused: $typingText)
                .frame(height: 132)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
                .focusRing(typingText)
        } accessory: {
            AddMenu(title: tr("Insert value", "값 넣기")) {
                ForEach(PluginValue.allCases, id: \.self) { value in
                    MenuRow(value.name(.current)) { inserter.insert(value.name(.current)) }
                }
            }
        }
    }

    private var shape: some View {
        DetailSection(title: tr("What is sent and returned", "주고받는 모양")) {
            VStack(alignment: .leading, spacing: Space.small) {
                ValueTextEditor(stored: part(\.body), json: true, language: .current, focused: $typingBody)
                    .frame(height: 72)
                    .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
                    .focusRing(typingBody)
                HStack(spacing: Space.medium) {
                    Text(tr("Where the summary is", "요약이 있는 곳")).textRole(.body)
                    PluginField(hint: tr("Empty: the whole answer", "비워 두면 답 전체가 요약이에요"), text: part(\.resultPath))
                }
                if previewing {
                    preview
                        .transition(Motion.reveal)
                }
            }
        } accessory: {
            ActionButton(previewing ? tr("Hide preview", "미리 보기 닫기") : tr("Preview what is sent", "보낼 내용 미리 보기"), kind: .quiet) {
                previewing.toggle()
            }
            // Its words change at once: fading one title into the other shows both for a moment.
            .transaction { $0.animation = nil }
        }
    }

    /// The request as it would go out for the made-up meeting, with the keys hidden.
    private var preview: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Text(tr("With the sample meeting the test sends", "테스트에 쓰는 샘플 회의로 채운 모습이에요"))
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
        let hidden = runner.keys(of: plugin).mapValues { _ in "••••••••" }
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
    @FocusState private var focused: Bool

    var body: some View {
        TextField(hint: hint, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: TextRole.secondary.size, design: .monospaced))
            .autocorrectionDisabled()
            .focused($focused)
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focusRing(focused)
            .accessibilityLabel(hint)
    }
}

/// Where a plugin sends: the method, the whole address, and its headers. A header's value is a key,
/// so it is typed hidden and kept in the Keychain.
private struct PluginAddress: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    @State private var rows: [Row] = []
    @State private var loaded = false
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
                    PluginField(hint: tr("Address, starting with https://", "https://로 시작하는 주소"), text: Binding(
                        get: { plugin.connection.url },
                        set: { url in change { $0.url = url } }))
                }
                // By id, not by binding: a row's fields must not write into a row that was just removed.
                ForEach(rows) { row in
                    line(row.id)
                        .transition(Motion.reveal)
                }
                if !keysSaved {
                    Text(tr("The Keychain didn't take the key, so it isn't saved.", "키체인에 키를 저장하지 못했어요."))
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
                .frame(width: 180)
            HStack(spacing: Space.small) {
                SecureField("", text: side(\.value, of: id), prompt: Text(tr("Value", "값")).foregroundStyle(Palette.secondary))
                    .textFieldStyle(.plain)
                    .textRole(.secondary)
                    .focused($typingKey, equals: id)
                    .accessibilityLabel(tr("Value", "값"))
                HStack(spacing: 4) {
                    Image(systemName: "lock")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(tr("Keychain", "키체인")).textRole(.small)
                }
                .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
            .focusRing(typingKey == id)
            RemoveButton(tr("Remove", "지우기")) { rows.removeAll { $0.id == id } }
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
        rows = plugin.connection.headers.map { Row(name: $0, value: keys[$0.trimmingCharacters(in: .whitespaces)] ?? "") }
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
        keysSaved = runner.setKeys(keys.filter { !$0.key.isEmpty }, of: plugin)
    }
}

/// The bottom of a plugin: whether the connection has passed its test, the test itself, and what
/// came back.
private struct PluginTestBar: View {
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    /// What came back shows in a panel over the page.
    @State private var showingAnswer = false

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
            Spacer(minLength: Space.small)
            if answer != nil {
                ActionButton(answerTitle, kind: .quiet) { showingAnswer = true }
            }
            if test == .running {
                // A test may wait up to thirty seconds, or three minutes for Codex: it can be stopped, also with Esc.
                ActionButton(tr("Stop test", "테스트 중지"), kind: .quiet) { runner.cancelTest(of: plugin) }
                    .keyboardShortcut(.cancelAction)
            } else {
                ActionButton(tr("Test", "테스트"), kind: plugin.testedAt == nil ? .primary : .secondary) {
                    runner.test(plugin)
                }
            }
        }
        // Over the page, so the settings stay where they are.
        .tactMenu(isPresented: $showingAnswer, width: 480, trailing: true) { height in
            if let answer {
                answerPanel(answer, height: min(height, 400))
            }
        }
        .padding(.horizontal, Metrics.inset)
        .frame(height: Metrics.band)
        // A summary shows by itself, an error's answer only when asked for; a new test puts the last one away.
        .onChange(of: test) { _, _ in
            showingAnswer = passed
        }
    }

    /// What came back, under its name: a summary as it will look in a transcript, or the server's own words.
    private func answerPanel(_ answer: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(passed ? tr("Summary of the sample meeting", "샘플 회의 요약") : tr("What came back", "받은 응답"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: Space.small)
                ActionButton(tr("Close", "닫기"), kind: .quiet) { showingAnswer = false }
            }
            .padding(.leading, Space.medium)
            .padding([.top, .trailing], Space.small)
            // As tall as the answer, up to the room there is; then it scrolls.
            ScrollView { answerText(answer) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: max(80, height - 44))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func answerText(_ answer: String) -> some View {
        Group {
            if passed {
                SummaryText(text: answer)
            } else {
                Text(answer)
                    .font(.system(size: TextRole.secondary.size, design: .monospaced))
                    .lineSpacing(2)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.medium)
    }

    private var passed: Bool {
        if case .passed = test {
            return true
        }
        return false
    }

    private var answerTitle: String {
        passed ? tr("Show the summary", "받은 요약 보기") : tr("Show the answer", "받은 응답 보기")
    }

    @ViewBuilder private var status: some View {
        switch test {
        case .running:
            ProgressView().controlSize(.small)
            line(tr("Testing…", "테스트 중…"), note: tr("Sending a sample meeting", "샘플 회의를 보내고 있어요"))
            // Codex can think for a minute or more: the time so far says it is still going.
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
                let took = runner.testTook[plugin.id].map { " · " + tr("took \(Self.seconds($0))", "\(Self.seconds($0)) 걸림") } ?? ""
                line(tr("Test passed", "테스트 통과"), note: "\(AppLanguage.current.day(testedAt)) \(AppLanguage.current.time(testedAt))" + took)
            } else {
                Image(systemName: "circle").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
                line(tr("Not tested", "테스트 전"), note: tr("It can make summaries once it passes the test", "테스트를 통과해야 요약에 쓸 수 있어요"))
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
            .lineLimit(1)
        if let note {
            Text(note)
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
    }
}
