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
            Text(tr("No speech detected in this recording, so there's nothing to summarize.",
                    "음성이 없는 녹음이라 요약할 내용이 없어요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
        } else if let plugin {
            HStack(spacing: Space.small) {
                pluginPicker(plugin)
                ActionButton(tr("Summarize", "요약 만들기"), systemImage: "sparkles", kind: .primary) { make(with: plugin) }
            }
            sendingNote(plugin)
        } else {
            noPlugin
        }
    }

    /// Nothing to make one with: the way to a plugin, or to turning them all off.
    @ViewBuilder private var noPlugin: some View {
        let added = !library.plugins.isEmpty
        Text(added ? tr("Enable a tested plugin to generate summaries.", "테스트를 통과하고 활성화한 플러그인이 있어야 요약할 수 있어요.")
            : tr("Add a plugin to summarize your transcripts.", "플러그인을 추가하면 대화 내용을 요약할 수 있어요."))
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
        VStack(spacing: Space.tight) {
            ActionButton(added ? tr("Open plugins", "플러그인 열기") : tr("Add plugin", "플러그인 추가"), systemImage: added ? nil : "plus") {
                navigation.page = .plugins
            }
            TurnOffPlugins()
        }
    }

    /// What leaves the Mac and where to, or that nothing does, under every button that sends it.
    private func sendingNote(_ plugin: Plugin) -> some View {
        Label(sendingLine(plugin), systemImage: plugin.kind.sendsIcon)
            .textRole(.secondary)
            .foregroundStyle(plugin.kind.sendsColor)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420)
    }

    /// Its rule will ask this plugin once the recording has what is listed. Asking now, or never by
    /// itself, is one press away.
    @ViewBuilder
    private func waiting(for plugin: Plugin) -> some View {
        let needs = summarizer.needs(of: recording)
        Label(tr("Automatically summarizes with \(plugin.name) when ready", "준비되면 \(plugin.name)에서 자동 요약해요"), systemImage: "clock")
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
        case .title: tr("Add a title", "제목 입력")
        case .names(let count): tr(count == 1 ? "Name 1 attendee" : "Name \(count) attendees", "참여자 \(count)명 이름 지정")
        }
    }

    /// What a summary made in parts is at. The first also stands for another summary on this Mac.
    private func title(of step: SummaryStep) -> String {
        switch step {
        case .waiting: tr("Continues after the current recording, transcription or summary", "진행 중인 녹음, 변환이나 다른 요약이 끝나면 이어서 요약해요")
        case .notes(let part, total: let count): tr("Taking notes \(part)/\(count)", "메모 정리 \(part)/\(count)")
        case .outline: tr("Sorting topics", "주제 정리")
        case .writing(let part, total: let count): tr("Writing \(part)/\(count)", "본문 작성 \(part)/\(count)")
        case .opening: tr("Finishing up", "마무리")
        }
    }

    @ViewBuilder
    private func making(_ name: String) -> some View {
        Text(tr("Summarizing with \(name)", "\(name)에서 요약 중")).textRole(.section)
        if let step = summarizer.steps[recording.id] {
            Text(title(of: step))
                .textRole(.secondary)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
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
            if waitsForOllama(after: failure) {
                Text(tr("Starts by itself once Ollama is running.", "Ollama를 실행하면 자동으로 요약해요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
            } else if isHeld(after: failure), let next = summarizer.plugin(for: recording) {
                Text(tr("Automatically summarizes with \(next.name) when ready", "준비되면 \(next.name)에서 자동 요약해요"))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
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
            // The settings of the one that failed, whichever is picked for the next try. They are no help
            // when its summary came but couldn't be saved.
            if failure != .notSaved, library.plugins.contains(where: { $0.id == asked }) {
                ActionButton(tr("Open plugin settings", "플러그인 설정 열기"), kind: .quiet) {
                    navigation.plugin = asked
                    navigation.page = .plugins
                }
            }
            if waitsForOllama(after: failure) || isHeld(after: failure) {
                ActionButton(tr("Turn off automatic summary", "자동 요약 끄기"), kind: .quiet) { summarizer.cancel(recording.id) }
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
            Text(tr("Your previous summary is still saved.", "이전 요약은 그대로 유지돼요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
        }
    }

    /// Its rule asked for it while Ollama wasn't running, and asks again once it is.
    private func waitsForOllama(after failure: PluginFailure) -> Bool {
        failure == .model(.ollamaNotRunning) && recording.summaryWaiting == true
    }

    /// Its rule asked in vain for a reason that passes, and asks again once something has changed.
    private func isHeld(after failure: PluginFailure) -> Bool {
        recording.summaryWaiting == true && failure != .notSaved && failure != .model(.ollamaNotRunning)
    }

    /// The kind of the plugin that made a summary, while that plugin is still there.
    private func kind(of summary: MeetingSummary) -> Plugin.Kind? {
        library.plugins.first { $0.id == summary.pluginID }?.kind
    }

    private func done(_ summary: MeetingSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Narrow, what went wrong with the file goes to a second line rather than cut the plugin's name.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.small) {
                    PluginMark(name: summary.pluginName, kind: kind(of: summary), size: 18)
                    Text(made(summary)).fixedSize()
                    fileError.fixedSize()
                    Spacer(minLength: Space.small)
                    buttons(summary)
                }
                HStack(spacing: Space.small) {
                    VStack(alignment: .leading, spacing: 3) {
                        maker(summary)
                        // It gives way first: its length doesn't decide where the buttons go.
                        fileError.frame(idealWidth: 100, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                    buttons(summary)
                }
                .padding(.vertical, Space.small)
                // Narrower still, in English: the buttons go under it, their icon in line with the text.
                VStack(alignment: .leading, spacing: 3) {
                    maker(summary)
                    fileError
                    buttons(summary).padding(.leading, -Space.medium)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Space.small)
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

    private func maker(_ summary: MeetingSummary) -> some View {
        HStack(spacing: Space.small) {
            PluginMark(name: summary.pluginName, kind: kind(of: summary), size: 18)
            Text(made(summary)).lineLimit(1)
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

    /// Why the summary's file couldn't be written. Where it is saved is in the header.
    @ViewBuilder private var fileError: some View {
        if let error = summarizer.fileErrors[recording.id] {
            HStack(spacing: Space.tight) {
                Text(ErrorText.show(error)).foregroundStyle(Palette.warning).lineLimit(1)
                ActionButton(tr("Save again", "다시 저장"), kind: .quiet) {
                    summarizer.export(recording.id, languageName: languageName)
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
                    MenuRow(other.name, detail: other.staysOnMac ? other.kind.sendsTo : other.destination,
                            trailing: other.id == plugin.id ? "checkmark" : nil) {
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

    /// "Sends title, date, and transcript to backend.example.com": what leaves the Mac, and where to.
    private func sendingLine(_ plugin: Plugin) -> String {
        if plugin.staysOnMac {
            return tr("Processed on this Mac only; nothing is sent anywhere else", "이 Mac에서만 처리하고 외부로 전송하지 않아요")
        }
        let host = plugin.destination ?? plugin.name
        let toHost = host + "\u{2060}" + AppLanguage.directionMarker(after: host)
        let names = plugin.sentValues.map { $0.name(.current) }
        guard !names.isEmpty else {
            return tr("Nothing from this note is sent to \(host)", "\(toHost) 이 기록의 내용은 전송하지 않아요")
        }
        let english = names.map { $0.lowercased() }.formatted(.list(type: .and).locale(Locale(identifier: "en")))
        let korean = names.joined(separator: ", ")
        return tr("Sends \(english) to \(host)", "\(korean)\(AppLanguage.objectMarker(after: korean)) \(toHost) 전송해요")
    }

    /// A summary of a real meeting may take up to five minutes, where a test takes thirty seconds. Codex,
    /// Claude Code, the model APIs and Ollama have limits of their own and name them.
    static func reason(_ failure: PluginFailure) -> String {
        failure == .timedOut ? tr("Timed out after 5 minutes", "5분 동안 응답이 없어요") : failure.title
    }
}

/// "Summarize again": with one plugin it starts at once, with more it asks which.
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
            ActionButton(tr("Summarize again", "다시 요약"), systemImage: "arrow.clockwise", kind: .quiet) {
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
    @Environment(\.reducesMotion) private var reduceMotion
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
