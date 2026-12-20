import DesignSystem
import SwiftUI
import TactCore

/// One setting of a meeting: its name, and its value at the far end. A line above it, except the
/// first: the next section's own line closes the last one.
struct SettingRow<Value: View>: View {
    let title: String
    var first = false
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(spacing: Space.medium) {
            // One line: cut short at the end in a very narrow window rather than broken mid-word.
            Text(title).textRole(.body).lineLimit(1)
            Spacer(minLength: 0)
            value()
        }
        .frame(height: Metrics.formRow)
        .overlay(alignment: .top) {
            if !first {
                Hairline()
            }
        }
    }
}

/// How a meeting's recordings get their summaries: by hand, or by themselves once they are worth the
/// money. Like everything about summaries, it shows only while plugins are on and one is ready.
struct MeetingSummarySection: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(Summarizer.self) private var summarizer
    let meeting: Meeting
    @State private var rowWidth: CGFloat = 1_000

    private var rule: SummaryRule { meeting.summaryRule ?? SummaryRule() }

    /// The plugins that passed their test and are on.
    private var ready: [Plugin] { library.plugins.filter(\.isReady) }

    var body: some View {
        if settings.pluginsEnabled, !ready.isEmpty {
            DetailSection(title: tr("Summary", "요약")) {
                VStack(spacing: 0) {
                    SettingRow(title: tr("Auto summary", "자동 요약"), first: true) {
                        SummaryAutoPicker(selection: Binding(get: { rule.auto }, set: { auto in change { $0.auto = auto } }),
                                          label: tr("Auto summary", "자동 요약"), compact: SummaryAutoPicker.compact(row: rowWidth))
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                    if rule.auto == .whenReady {
                        SettingRow(title: tr("Wait for", "기다릴 것")) {
                            PopUpValue(label: tr("Wait for", "기다릴 것"), value: rule.wait.title(.current), width: 220) {
                                ForEach(SummaryWait.allCases, id: \.self) { wait in
                                    choice(wait.title(.current), on: wait == rule.wait) { change { $0.wait = wait } }
                                }
                            }
                        }
                        .transition(Motion.reveal)
                    }
                    SettingRow(title: tr("Plugin", "플러그인")) { pluginMenu }
                    SettingRow(title: tr("Save summaries in", "요약 저장 위치")) { folderMenu }
                }
                .animation(Motion.row, value: rule.auto)
            }
        }
    }

    /// The value is the plugin that will be asked; the first choice leaves it to Settings.
    private var pluginMenu: some View {
        let own = library.plugins.first { $0.id == rule.pluginID }
        let standard = ready.first { $0.id == settings.summaryPluginID } ?? ready.first
        // Left to Settings, the value says so, with what Settings picks now: the ticked row and the
        // value then agree.
        let value = own?.name ?? Self.fromSettings(standard?.name ?? "")
        return PopUpValue(label: tr("Plugin", "플러그인"), value: value, width: 240) {
            choice(tr("Same as Settings", "설정과 동일"), on: own == nil) { change { $0.pluginID = nil } }
            MenuDivider()
            ForEach(ready) { plugin in
                choice(plugin.name, on: plugin.id == own?.id) { change { $0.pluginID = plugin.id } }
            }
        }
    }

    /// The value is the folder a summary will go to; the first choice leaves it to Settings.
    private var folderMenu: some View {
        let beside = tr("Same folder as the transcript", "회의록과 같은 폴더")
        // Not `library.folder`, which answers with the first folder when it finds none.
        let folder = { (place: SummaryPlace) -> Folder? in
            if case .folder(let id) = place {
                return library.folders.first { $0.id == id }
            }
            return nil
        }
        let shown = rule.place == .standard ? settings.summaryRule.place : rule.place
        let name = folder(shown)?.name ?? beside
        return PopUpValue(label: tr("Save summaries in", "요약 저장 위치"), value: rule.place == .standard ? Self.fromSettings(name) : name,
                          width: 260) {
            choice(tr("Same as Settings", "설정과 동일"), on: rule.place == .standard) { change { $0.place = .standard } }
            MenuDivider()
            choice(beside, on: rule.place == .besideTranscript) { change { $0.place = .besideTranscript } }
            ForEach(library.folders) { other in
                choice(other.name, on: rule.place == .folder(other.id)) { change { $0.place = .folder(other.id) } }
            }
        }
    }

    /// "Same as Settings · Alli".
    private static func fromSettings(_ value: String) -> String {
        tr("Same as Settings · \(value)", "설정과 동일 · \(value)")
    }

    private func choice(_ title: String, on: Bool, pick: @escaping () -> Void) -> some View {
        MenuRow(title, trailing: on ? "checkmark" : nil, action: pick)
    }

    /// Saves the rule, then looks again at the recordings that wait for a summary: one of them may have
    /// what the new rule asks, or wait for nothing any more.
    private func change(_ edit: (inout SummaryRule) -> Void) {
        var meeting = meeting
        var rule = rule
        edit(&rule)
        meeting.summaryRule = rule
        try? library.update(meeting)
        summarizer.checkWaiting()
    }
}

/// The three auto-summary choices side by side, or a menu where a narrow window has no room for them:
/// in English they made the page wider than the window at its smallest.
struct SummaryAutoPicker: View {
    @Binding var selection: SummaryAuto
    let label: String
    let compact: Bool

    /// The row is too narrow for the title and the three choices beside it.
    static func compact(row width: CGFloat, note: Bool = false) -> Bool {
        let needed: CGFloat = AppLanguage.current == .korean ? 300 : 440
        return width < needed + (note ? 80 : 0)
    }

    var body: some View {
        if compact {
            PopUpValue(label: label, value: selection.title(.current), width: 180) {
                ForEach(SummaryAuto.allCases, id: \.self) { auto in
                    MenuRow(auto.title(.current), trailing: auto == selection ? "checkmark" : nil) { selection = auto }
                }
            }
        } else {
            Segmented(selection: $selection, options: SummaryAuto.allCases) { $0.title(.current) }
        }
    }
}
