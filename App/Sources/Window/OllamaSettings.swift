import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// An Ollama plugin's settings: whether Ollama runs on this Mac, the model, and how a long note is
/// summarized. Picking a model tests the plugin by itself.
struct OllamaSettings: View {
    @Environment(Library.self) private var library
    @Environment(PluginRunner.self) private var runner
    let plugin: Plugin
    /// The models installed in Ollama, once asked for.
    @State private var models: [ModelChoice]?
    /// Asks for them; nil while nothing is being asked.
    @State private var loading: Task<Void, Never>?
    @State private var failure: PluginFailure?

    /// As it is saved now: an answer can come after the view was made.
    private var current: Plugin { library.plugins.first { $0.id == plugin.id } ?? plugin }
    private var connection: OllamaConnection { current.ollama }

    var body: some View {
        DetailSection(title: tr("Connection", "연결"), detail: Plugin.Kind.ollama.sendsTo, rule: false) {
            VStack(alignment: .leading, spacing: Space.small) {
                PluginRow("Ollama") {
                    state
                    Spacer(minLength: Space.small)
                    ActionButton(tr("Refresh list", "목록 새로고침"), systemImage: "arrow.clockwise", iconOnly: true) { loadModels() }
                        .disabled(loading != nil)
                }
                PluginRow(tr("Model", "모델")) {
                    modelMenu
                    Spacer(minLength: 0)
                }
                help
                longNotes
            }
        }
        .onAppear(perform: loadModels)
        .onDisappear {
            loading?.cancel()
            loading = nil
        }
    }

    // MARK: Ollama

    @ViewBuilder private var state: some View {
        if loading != nil {
            Spinner()
            Text(tr("Checking…", "확인 중…")).textRole(.secondary).foregroundStyle(Palette.secondary)
        } else if let failure {
            Text(isNotRunning ? tr("Not running", "실행 중이 아님") : failure.title)
                .textRole(.secondary)
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
        } else if let models {
            Text(models.isEmpty ? tr("No models installed", "설치된 모델 없음")
                : tr(models.count == 1 ? "Running · 1 model" : "Running · \(models.count) models", "실행 중 · 모델 \(models.count)개"))
                .textRole(.secondary)
                .lineLimit(1)
        }
    }

    private var isNotRunning: Bool { failure == .model(.ollamaNotRunning) }

    private var isOutdated: Bool {
        if case .model(.ollamaOutdated) = failure {
            return true
        }
        return false
    }

    /// What to do when there is no model to choose.
    @ViewBuilder private var help: some View {
        if isNotRunning {
            note(tr("Ollama isn't running. Install or open it, then refresh.",
                    "Ollama가 실행 중이 아니에요. 설치하거나 실행한 뒤 새로고침해 주세요."))
        }
        if isNotRunning || isOutdated {
            ActionButton(tr("Download Ollama", "Ollama 다운로드"), systemImage: "arrow.up.right") {
                if let url = URL(string: "https://ollama.com/download") {
                    NSWorkspace.shared.open(url)
                }
            }
        } else if let models, models.isEmpty {
            note(tr("Install a model by running this in Terminal, then refresh. It takes about 8 GB of memory.",
                    "터미널에서 아래 명령을 실행해 모델을 설치한 뒤 새로고침해 주세요. 메모리를 약 8GB 사용해요."))
            Text(verbatim: "ollama pull gemma4:12b")
                .font(.system(size: TextRole.secondary.size, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .textRole(.small)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Model

    private var modelTitle: String {
        let chosen = connection.model
        if chosen.isEmpty {
            return tr("Choose a model", "모델 선택")
        }
        return models?.first { $0.id == chosen }?.name ?? chosen
    }

    private var modelMenu: some View {
        let chosen = connection.model
        let listed = models ?? []
        return PopUpValue(label: tr("Model", "모델"), value: modelTitle, width: 300, trailing: false, scrolls: true) {
            ForEach(listed) { model in
                MenuRow(model.name, trailing: model.id == chosen ? "checkmark" : nil) {
                    change { $0.model = model.id }
                }
            }
            // Removed from Ollama since it was chosen.
            if !chosen.isEmpty, !listed.contains(where: { $0.id == chosen }) {
                MenuRow(chosen, detail: tr("Not installed", "설치되지 않음"), trailing: "checkmark") {}
            }
        }
        .disabled(listed.isEmpty)
        .opacity(listed.isEmpty ? 0.5 : 1)
    }

    /// Asks Ollama on this Mac for its models.
    private func loadModels() {
        loading?.cancel()
        loading = Task {
            let result = await OllamaClient.models()
            guard !Task.isCancelled else {
                return
            }
            loading = nil
            switch result {
            case .success(let found):
                models = found
                failure = nil
            case .failure(let failure):
                models = nil
                self.failure = failure
            }
        }
    }

    // MARK: Long notes

    @ViewBuilder private var longNotes: some View {
        let title = tr("Summarize in parts when longer than 20 minutes", "20분이 넘으면 나눠서 요약")
        PluginRow(tr("Long notes", "긴 기록")) {
            Text(title)
                .textRole(.secondary)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.small)
            Toggle(title, isOn: Binding(get: { connection.splits }, set: { on in change { $0.splits = on } }))
                .toggleStyle(PlainSwitch())
        }
        .frame(minHeight: Metrics.control)
        note(tr("Slower, but less of a long meeting's later part gets left out.", "시간이 더 걸리지만 긴 회의의 뒷부분이 빠지는 일을 줄여요."))
    }

    private func change(_ edit: (inout OllamaConnection) -> Void) {
        var changed = current
        edit(&changed.ollama)
        runner.save(changed)
    }
}
