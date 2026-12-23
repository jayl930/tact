import DesignSystem
import SwiftUI
import TactCore

/// One setting of a meeting: its name, and its value at the far end. A line above it, except the
/// first: the next section's own line closes the last one.
struct SettingRow<Value: View>: View {
    let title: String
    var first = false
    /// Puts a "?" after the title. `choice` is the one in use, of those it explains.
    var explanation: Explanation?
    var choice: Int?
    @ViewBuilder let value: () -> Value

    var body: some View {
        // The value goes under the name where the two don't fit side by side.
        RowFit {
            HStack(spacing: 2) {
                Text(title).textRole(.body).lineLimit(1)
                if let explanation {
                    ExplanationButton(about: explanation, current: choice)
                }
            }
            // One view, whatever the value is made of: RowFit lays out exactly two, and a value of
            // several views (Codex's path, how it was found and its buttons) was drawn in one pile.
            HStack(spacing: Space.small) { value() }
        }
        .padding(.vertical, Space.small)
        .frame(minHeight: Metrics.formRow)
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
                        SegmentedOrMenu(selection: Binding(get: { rule.auto }, set: { auto in change { $0.auto = auto } }),
                                        options: SummaryAuto.allCases, label: tr("Auto summary", "자동 요약"),
                                        compact: rowIsNarrow(rowWidth, english: 440, korean: 300)) { $0.title(.current) }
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
                }
                .animation(Motion.expand, value: rule.auto)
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
