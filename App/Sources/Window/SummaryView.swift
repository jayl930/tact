import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// The Summary side of a transcript: none yet, waiting for its rule, being made, failed, or the summary
/// itself. Nothing is sent until the user presses the button or the rule they set says so, and a line
/// says what goes where.
struct SummaryView: View {
    @Environment(Library.self) private var library
    @Environment(Summarizer.self) private var summarizer
    @Environment(Navigation.self) private var navigation
    let recording: Recording
    /// The plugin picked here, for this transcript; nil is the one its meeting or Settings names.
    @State private var pickedID: Plugin.ID?
    @State private var fileWasEdited = false
    @State private var copied = false

    private var languageName: String { Languages.name(recording.language) }

    /// The plugins that passed their test and are on.
    private var ready: [Plugin] { library.plugins.filter(\.isReady) }

    private var plugin: Plugin? {
        ready.first { $0.id == pickedID } ?? summarizer.plugin(for: recording) ?? ready.first
    }

    var body: some View {
        Group {
            switch summarizer.states[recording.id] {
            case .making(let name):
                centered { making(name) }
            case .failed(let failure, let asked):
                centered { failed(failure, asked: asked) }
            case nil:
                if let summary = recording.summary {
                    done(summary)
                } else if recording.summaryWaiting == true, let asked = summarizer.plugin(for: recording) {
                    centered { waiting(for: asked) }
                } else {
                    centered { none }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert(tr("The summary file was edited", "요약 파일이 수정됐어요"), isPresented: $fileWasEdited) {
            Button(tr("Overwrite", "덮어쓰기"), role: .destructive) {
                summarizer.export(recording.id, languageName: languageName, force: true)
            }
            Button(tr("Keep my edits", "파일 유지"), role: .cancel) {}
        } message: {
            Text(tr("The summary is saved in Tact. Overwrite the file with it? Your edits in the file will be lost.",
                    "요약은 Tact에 저장돼 있어요. 파일도 덮어쓸까요? 파일에서 직접 수정한 내용은 사라져요."))
        }
    }

    private func centered(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: Space.medium, content: content)
            .padding(.horizontal, Metrics.inset)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: States

    @ViewBuilder private var none: some View {
        Text(tr("No summary yet", "아직 요약이 없어요")).textRole(.section)
        // Silence would only cost a request that comes back with nothing to say.
        if let result = recording.result, !Transcript.hasSpeech(result) {
            Text(tr("No one speaks in this recording, so there is nothing to summarize.",
                    "말소리가 없는 녹음이라 요약할 내용이 없어요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
        } else if let plugin {
            HStack(spacing: Space.small) {
                pluginPicker(plugin)
                ActionButton(tr("Summarize", "요약 만들기"), systemImage: "sparkles", kind: .primary) { make(with: plugin) }
            }
            sendingNote(plugin)
        }
    }

    /// What leaves the Mac and where to, under every button that sends it.
    private func sendingNote(_ plugin: Plugin) -> some View {
        Label(sendingLine(plugin), systemImage: "cloud")
            .textRole(.secondary)
            .foregroundStyle(Palette.warning)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420)
    }

    /// Its rule will ask this plugin once the recording has what is listed. Asking now, or never by
    /// itself, is one press away.
    @ViewBuilder
    private func waiting(for plugin: Plugin) -> some View {
        let needs = summarizer.needs(of: recording)
        Label(tr("Summarizes with \(plugin.name) when ready", "준비되면 \(plugin.name)에서 요약해요"), systemImage: "clock")
            .textRole(.section)
        if !needs.isEmpty {
            VStack(alignment: .leading, spacing: Space.small) {
                ForEach(needs, id: \.self) { need in
                    HStack(spacing: Space.small) {
                        Image(systemName: "circle").foregroundStyle(Palette.secondary)
                        Text(title(of: need))
                    }
                    .textRole(.body)
                }
            }
            .padding(.horizontal, Space.medium)
            .padding(.vertical, 12)
            .frame(minWidth: 280, alignment: .leading)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.card))
        }
        HStack(spacing: Space.small) {
            ActionButton(tr("Summarize now", "지금 만들기"), systemImage: "sparkles") { make(with: plugin) }
            ActionButton(tr("Turn off automatic summary", "자동 요약 끄기"), kind: .quiet) { summarizer.stopWaiting(recording.id) }
        }
        sendingNote(plugin)
    }

    private func title(of need: SummaryNeed) -> String {
        switch need {
        case .title: tr("Give it a title", "제목 정하기")
        case .names(let count): tr(count == 1 ? "Name 1 attendee" : "Name \(count) attendees", "참석자 \(count)명 이름 정하기")
        }
    }

    @ViewBuilder
    private func making(_ name: String) -> some View {
        Text(tr("Summarizing with \(name)", "\(name)에서 요약 중")).textRole(.section)
        WaitingBar().frame(width: 180)
        // A long meeting can take minutes: the time so far says it is still going.
        if let start = summarizer.startedAt[recording.id] {
            TimelineView(.periodic(from: start, by: 1)) { context in
                Text(RecorderRow.format(max(0, context.date.timeIntervalSince(start))))
                    .textRole(.secondary)
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
            }
        }
        ActionButton(tr("Cancel", "취소"), kind: .quiet) { summarizer.cancel(recording.id) }
    }

    @ViewBuilder
    private func failed(_ failure: PluginFailure, asked: Plugin.ID) -> some View {
        Text(tr("Couldn’t make the summary", "요약을 만들지 못했어요")).textRole(.section)
        VStack(spacing: Space.tight) {
            Label(Self.reason(failure), systemImage: "xmark")
                .textRole(.secondary)
                .foregroundStyle(Palette.failed)
            if let detail = failure.detail {
                Text(detail)
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        // Trying again on one line, the ways out on the next: in one row they ran into each other in
        // a narrow window.
        if let plugin {
            HStack(spacing: Space.small) {
                pluginPicker(plugin)
                ActionButton(tr("Try again", "다시 시도"), systemImage: "arrow.clockwise") { make(with: plugin) }
            }
        }
        HStack(spacing: Space.small) {
            // The settings of the one that failed, whichever is picked for the next try.
            if library.plugins.contains(where: { $0.id == asked }) {
                ActionButton(tr("Open plugin settings", "플러그인 설정 열기"), kind: .quiet) {
                    navigation.plugin = asked
                    navigation.page = .plugins
                }
            }
            // The summary made before is still there, and says so.
            if recording.summary != nil {
                ActionButton(tr("Show the last summary", "이전 요약 보기"), kind: .quiet) { summarizer.dismiss(recording.id) }
            } else if plugin == nil {
                ActionButton(tr("Close", "닫기"), kind: .quiet) { summarizer.dismiss(recording.id) }
            }
        }
        .fixedSize()
        if recording.summary != nil {
            Text(tr("The last summary is kept.", "이전 요약은 그대로 있어요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
        }
    }

    /// The kind of the plugin that made a summary, while that plugin is still there.
    private func kind(of summary: MeetingSummary) -> Plugin.Kind? {
        library.plugins.first { $0.id == summary.pluginID }?.kind
    }

    private func done(_ summary: MeetingSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Narrow, the file goes to a second line rather than cut the plugin's name and the file's.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.small) {
                    PluginMark(name: summary.pluginName, kind: kind(of: summary), size: 18)
                    Text(made(summary)).fixedSize()
                    Text("·").foregroundStyle(Palette.off)
                    file.fixedSize()
                    Spacer(minLength: Space.small)
                    buttons(summary)
                }
                HStack(spacing: Space.small) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: Space.small) {
                            PluginMark(name: summary.pluginName, kind: kind(of: summary), size: 18)
                            Text(made(summary)).lineLimit(1)
                        }
                        file
                    }
                    Spacer(minLength: Space.small)
                    buttons(summary)
                }
                .padding(.vertical, Space.small)
            }
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, Metrics.inset)
            .frame(minHeight: Metrics.formRow)
            ScrollView {
                SummaryText(text: summary.text)
                    // Prose stops where it is still easy to read; the rest of the page fills the window.
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: Space.tight, leading: Metrics.inset, bottom: Space.large, trailing: Metrics.inset))
            }
        }
    }

    private func made(_ summary: MeetingSummary) -> String {
        "\(summary.pluginName) · \(AppLanguage.current.dayAndTime(summary.createdAt))"
    }

    private func buttons(_ summary: MeetingSummary) -> some View {
        HStack(spacing: Space.small) {
            ActionButton(copied ? tr("Copied", "복사됨") : tr("Copy", "복사"), systemImage: copied ? "checkmark" : "doc.on.doc",
                         kind: .quiet) { copy(summary) }
                // One title, then the other: two titles fading into each other read as a blur.
                .transaction { $0.animation = nil }
            RemakeButton(plugins: ready, current: summary.pluginID, note: plugin.map(sendingLine)) { make(with: $0) }
        }
    }

    /// Where the summary's file is, or that it has none.
    @ViewBuilder private var file: some View {
        if let error = summarizer.fileErrors[recording.id] {
            notSaved(ErrorText.show(error))
        } else if let path = recording.summaryPath {
            FolderLink(file: URL(fileURLWithPath: path))
        } else {
            notSaved(tr("Not saved as a file", "파일로 저장되지 않았어요"))
        }
    }

    private func notSaved(_ why: String) -> some View {
        HStack(spacing: Space.tight) {
            Text(why).foregroundStyle(Palette.warning).lineLimit(1)
            ActionButton(tr("Save again", "다시 저장"), kind: .quiet) {
                if !summarizer.export(recording.id, languageName: languageName, force: false) {
                    fileWasEdited = true
                }
            }
        }
    }

    // MARK: Parts

    /// One plugin is only named; more can be chosen between.
    @ViewBuilder
    private func pluginPicker(_ plugin: Plugin) -> some View {
        if ready.count > 1 {
            PopUpValue(label: Page.plugins.title, value: plugin.name, width: 260, trailing: false) {
                // Where each one sends, so two with like names are told apart.
                ForEach(ready) { other in
                    MenuRow(other.name, detail: other.destination, trailing: other.id == plugin.id ? "checkmark" : nil) {
                        pickedID = other.id
                    }
                }
                MenuDivider()
                MenuRow(tr("Plugin settings…", "플러그인 설정…")) {
                    navigation.plugin = plugin.id
                    navigation.page = .plugins
                }
            }
        } else {
            HStack(spacing: 6) {
                PluginMark(name: plugin.name, kind: plugin.kind, size: 18)
                Text(plugin.name).textRole(.secondary).lineLimit(1)
            }
        }
    }

    private func make(with plugin: Plugin) {
        // The picker stays on the one that was asked, also after it failed.
        pickedID = plugin.id
        summarizer.summarize(recording.id, with: plugin, languageName: languageName)
    }

    private func copy(_ summary: MeetingSummary) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary.text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: Motion.savedFor)
            copied = false
        }
    }

    /// "Sends the title, date and transcript to backend.example.com": what leaves the Mac, and where to.
    private func sendingLine(_ plugin: Plugin) -> String {
        let host = plugin.destination ?? plugin.name
        let names = plugin.sentValues.map { $0.name(.current) }
        guard !names.isEmpty else {
            return tr("Sends nothing from this meeting to \(host)", "\(host)에 이 회의의 내용은 보내지 않아요")
        }
        let english = names.map { $0.lowercased() }.formatted(.list(type: .and).locale(Locale(identifier: "en")))
        let korean = names.joined(separator: ", ")
        return tr("Sends the \(english) to \(host)", "\(korean)\(AppLanguage.objectMarker(after: korean)) \(host)에 보내요")
    }

    /// A summary of a real meeting may take up to five minutes, where a test takes thirty seconds.
    static func reason(_ failure: PluginFailure) -> String {
        failure == .timedOut ? tr("No answer within 5 minutes", "5분 안에 답이 없어요") : failure.title
    }
}

/// "Make again": with one plugin it starts at once, with more it asks which.
private struct RemakeButton: View {
    let plugins: [Plugin]
    /// The one that wrote the summary shown, ticked in the menu as in the first picker.
    let current: Plugin.ID?
    /// What will be sent where, shown while the pointer rests on it.
    let note: String?
    let make: (Plugin) -> Void
    @State private var open = false

    var body: some View {
        if let first = plugins.first {
            ActionButton(tr("Make again", "다시 만들기"), systemImage: "arrow.clockwise", kind: .quiet) {
                if plugins.count == 1 {
                    make(first)
                } else {
                    open.toggle()
                }
            }
            .help(plugins.count == 1 ? note ?? "" : "")
            .tactMenu(isPresented: $open, width: 220, trailing: true) { _ in
                ForEach(plugins) { plugin in
                    MenuRow(plugin.name, trailing: plugin.id == current ? "checkmark" : nil) { make(plugin) }
                }
            }
        }
    }
}

/// The thin line while Tact waits for an answer it can't measure: a part of it goes from end to end.
private struct WaitingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var atEnd = false

    var body: some View {
        GeometryReader { space in
            let part = space.size.width * 0.35
            let room = space.size.width - part
            Capsule().fill(Palette.track)
            Capsule()
                .fill(Palette.on)
                .frame(width: part)
                // With Reduce Motion on it rests in the middle.
                .offset(x: reduceMotion ? room / 2 : (atEnd ? room : 0))
        }
        .frame(height: 4)
        .onAppear {
            if !reduceMotion {
                withAnimation(Motion.waiting) { atEnd = true }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A summary drawn from its Markdown: titles, lists and plain lines, with bold, italics and links
/// inside them. Anything else a plugin wrote is shown as it came.
struct SummaryText: View {
    let text: String

    var body: some View {
        let blocks = SummaryBlock.parse(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                line(block)
                    .padding(.top, index == 0 ? 0 : space(above: block))
            }
        }
        .textRole(.transcript)
        .lineSpacing(5)
        .foregroundStyle(Palette.text)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func line(_ block: SummaryBlock) -> some View {
        switch block {
        case .heading(let level, let title):
            Text(Self.inline(title))
                .font(.system(size: Self.titleSize(level), weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let depth, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(marker).monospacedDigit().foregroundStyle(Palette.secondary)
                Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(min(depth, 4)) * 18)
        case .text(let text):
            Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
        case .gap:
            Color.clear.frame(height: 1)
        }
    }

    /// A summary is a document inside the window: its first title is as large as a page's, the
    /// titles under it step down to the text's own size.
    private static func titleSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: TextRole.title.size
        case 2: 16
        default: TextRole.transcript.size
        }
    }

    private func space(above block: SummaryBlock) -> CGFloat {
        switch block {
        case .heading(let level, _): level <= 2 ? 20 : 14
        case .item: 5
        case .text: 8
        case .gap: 6
        }
    }

    /// Bold, italics, code and links of one line. A link opens only if it leads to the web: a plugin's
    /// answer must not be able to open a file or another app.
    static func inline(_ line: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var text = try? AttributedString(markdown: line, options: options) else {
            return AttributedString(line)
        }
        let elsewhere = text.runs.filter { run in
            run.link.map { !["https", "http"].contains($0.scheme?.lowercased() ?? "") } ?? false
        }
        for range in elsewhere.map(\.range) {
            text[range].link = nil
        }
        return text
    }
}
