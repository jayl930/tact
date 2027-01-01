import AppKit
import AVFoundation
import Combine
import DesignSystem
import ServiceManagement
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// The parts of Settings, each its own row in the list.
enum SettingsSection: CaseIterable {
    case general, recording, typing, saving, words, model, plugins, about

    @MainActor var title: String {
        switch self {
        case .general: tr("General", "일반")
        case .recording: tr("Recording", "녹음")
        case .typing: tr("Voice typing", "음성 입력")
        case .saving: tr("Saving", "저장")
        case .words: tr("Glossary", "단어장")
        case .model: tr("Transcription model", "텍스트 변환 모델")
        case .plugins: Page.plugins.title
        case .about: tr("About", "정보")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .recording: "mic"
        case .typing: "text.cursor"
        case .saving: "folder"
        case .words: "character.book.closed"
        case .model: "waveform"
        case .plugins: Page.plugins.icon
        case .about: "info.circle"
        }
    }
}

struct SettingsPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(ModelStore.self) private var models
    @Environment(NeuralEngineStore.self) private var neuralEngine
    @Environment(\.appActions) private var actions
    @Environment(Navigation.self) private var navigation
    @Environment(Updates.self) private var updates
    @Environment(RecordingAccess.self) private var access
    @Environment(Hotkey.self) private var hotkey
    /// The button of the record shortcut waits for the next one.
    @State private var choosesShortcut = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var autoRowWidth: CGFloat = 1_000
    @State private var keepRowWidth: CGFloat = 1_000
    @State private var microphones: [Microphone] = []
    @State private var systemMicrophone: Microphone?
    /// The model whose delete is being asked about.
    @State private var deletingModel: String?
    /// Pressed + Add in the glossary's header.
    @State private var addWord = 0

    var body: some View {
        ListDetail {
            ListColumn(title: Page.settings.title) {
                Highlight(picked) { lit in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(SettingsSection.allCases, id: \.self) { section in
                            PickRow(title: section.title, update: section == .about, selected: section == lit) {
                                navigation.settingsSection = section
                            } icon: {
                                Image(systemName: section.symbol)
                            }
                        }
                    }
                }
            }
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HeaderBand {
                    PageTitle(picked.title)
                    Spacer(minLength: Space.small)
                    if picked == .words {
                        ActionButton(tr("Add", "추가"), systemImage: "plus") { addWord += 1 }
                    }
                }
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        section(picked)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.top, Space.small)
                    .padding(.bottom, Space.xlarge)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .id(picked)
        }
        .onRequest([.previous, .next]) { command in
            navigation.settingsSection = rowBeside(picked, in: SettingsSection.allCases, command) ?? picked
        }
        .onAppear(perform: findMicrophones)
        // Microphones come and go while the page is open.
        .onReceive(Self.deviceChanges(AVCaptureDevice.wasConnectedNotification)) { _ in findMicrophones() }
        .onReceive(Self.deviceChanges(AVCaptureDevice.wasDisconnectedNotification)) { _ in findMicrophones() }
    }

    private var picked: SettingsSection { navigation.settingsSection }

    @ViewBuilder private func section(_ section: SettingsSection) -> some View {
        @Bindable var settings = settings
        switch section {
        case .general: general
        case .recording: recording
        case .typing: TypingSettings()
        case .saving: saving
        case .words: GlossaryEditor(glossary: $settings.glossary, addRequest: addWord)
        case .model: model
        case .plugins: plugins
        case .about:
            row(tr("Guide", "가이드")) {
                ActionButton(tr("Open", "열기"), systemImage: "arrow.up.right", kind: .quiet, action: Guide.open)
            }
            row(tr("Send feedback", "의견 보내기"), detail: " · GitHub") {
                ActionButton(tr("Open", "열기"), systemImage: "arrow.up.right", kind: .quiet) {
                    Self.open("https://github.com/jayl930/tact/issues/new")
                }
            }
            row("Tact \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                ActionButton(updates.isAvailable ? tr("Update", "업데이트") : tr("Check for updates", "업데이트 확인")) { actions.checkForUpdates() }
            }
            // Tact is open source: where its code lives, and what anyone may do with it.
            row(tr("Source code", "소스 코드"), detail: " · GitHub") {
                ActionButton(tr("Open", "열기"), systemImage: "arrow.up.right", kind: .quiet) { Self.open("https://github.com/jayl930/tact") }
            }
            row(tr("License", "라이선스"), detail: " · Apache 2.0") {
                ActionButton(tr("Show", "보기"), systemImage: "arrow.up.right", kind: .quiet) {
                    Self.open("https://github.com/jayl930/tact/blob/main/LICENSE")
                }
            }
        }
    }

    @ViewBuilder private var general: some View {
        @Bindable var settings = settings
        row(tr("Appearance", "화면 모드")) {
            // Without animation: the whole window changes at once, so a sliding thumb kept this one
            // control in the old colors for a moment.
            Segmented(selection: Binding(get: { settings.appearance }, set: { appearance in
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { settings.appearance = appearance }
            }), options: AppSettings.Appearance.allCases) { $0.title }
        }
        row(tr("App language", "앱 언어")) {
            Segmented(selection: $settings.appLanguage, options: AppLanguage.allCases) { $0.title }
        }
        shortcutRow
        row(tr("Open at login", "로그인 시 열기")) {
            Toggle(tr("Open at login", "로그인 시 열기"), isOn: $openAtLogin)
                .toggleStyle(PlainSwitch())
                .onChange(of: openAtLogin) { _, on in
                    if on {
                        try? SMAppService.mainApp.register()
                    } else {
                        try? SMAppService.mainApp.unregister()
                    }
                    // Shows what macOS did, not what was asked: registering can be refused.
                    openAtLogin = SMAppService.mainApp.status == .enabled
                }
        }
        row(tr("Show in Dock", "Dock에 표시")) {
            Toggle(tr("Show in Dock", "Dock에 표시"), isOn: $settings.showsInDock)
                .toggleStyle(PlainSwitch())
        }
    }

    private var shortcutRow: some View {
        let note: String? = if choosesShortcut {
            tr("Press a letter or number with at least two of ⌃ ⌥ ⇧ ⌘.", "⌃ ⌥ ⇧ ⌘ 중 두 개 이상과 글자나 숫자를 함께 눌러 주세요.")
        } else {
            hotkey.isRefused ? tr("Another app uses this shortcut. Choose another one.", "다른 앱에서 쓰는 단축키예요. 다른 단축키를 선택해 주세요.") : nil
        }
        return row(tr("Record shortcut", "녹음 단축키"), note: note) { ShortcutField(isListening: $choosesShortcut) }
    }

    @ViewBuilder private var recording: some View {
        @Bindable var settings = settings
        row(tr("Microphone", "마이크")) { microphoneMenu }
        row(tr("Clean up voice", "소음 억제"),
            note: tr("Active in In person and Hybrid modes only. Other apps may sound quieter.",
                     "대면·하이브리드 모드에서만 작동해요. 켜면 다른 앱의 소리가 작아질 수 있어요.")) {
            Toggle(tr("Clean up voice", "소음 억제"), isOn: Binding(
                get: { settings.voiceCleanup != .off },
                set: { settings.voiceCleanup = $0 ? .inPersonAndHybrid : .off }))
                .toggleStyle(PlainSwitch())
        }
        row(tr("System audio", "시스템 오디오"),
            note: tr("Required for online and hybrid meetings. Without it, Automatic mode records your mic only.",
                     "온라인·하이브리드 녹음에 필요해요. 권한이 없으면 자동 모드에서 마이크만 녹음돼요.")) {
            switch access.systemAudio {
            case .allowed:
                // Where to turn it off again.
                ActionButton(tr("Allowed", "허용됨"), systemImage: "checkmark") { access.openSystemAudioSettings() }
                    .help(tr("Open System Settings", "시스템 설정 열기"))
            case .needsReopening:
                HStack(spacing: Space.tight) {
                    ActionButton(tr("Open System Settings", "시스템 설정 열기"), systemImage: "gearshape", kind: .quiet, iconOnly: true) {
                        access.openSystemAudioSettings()
                    }
                    ActionButton(tr("Reopen Tact", "Tact 다시 열기")) { access.reopenTact() }
                }
            case .notAllowed:
                ActionButton(tr("Allow…", "허용…")) { access.allowSystemAudio() }
            }
        }
        row(tr("Ask to record meetings", "회의 녹음 묻기"),
            note: tr("Prompts when a meeting starts or ends in Zoom, Chrome, and other apps.", "Zoom, Chrome 등에서 회의가 시작되거나 끝나면 녹음 여부를 물어봐요.")) {
            Toggle(tr("Ask to record meetings", "회의 녹음 묻기"), isOn: $settings.asksToRecord)
                .toggleStyle(PlainSwitch())
        }
        if settings.asksToRecord, !settings.unaskedApps.isEmpty {
            row(tr("Don’t ask for", "묻지 않는 앱")) { UnaskedApps(apps: $settings.unaskedApps) }
        }
        row(tr("Keep audio", "오디오 보관"), note: tr("Notes and transcripts are never deleted.", "텍스트 기록은 삭제되지 않아요.")) {
            SegmentedOrMenu(selection: $settings.keepRecordings, options: AppSettings.KeepRecordings.allCases,
                            label: tr("Keep audio", "오디오 보관"), compact: rowIsNarrow(keepRowWidth, english: 560, korean: 420),
                            menuWidth: 140) { $0.title }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { keepRowWidth = $0 }
    }

    /// For recordings without a meeting; each meeting has its own on the Meetings page.
    @ViewBuilder private var saving: some View {
        @Bindable var settings = settings
        Text(tr("Unassigned notes", "회의 미지정 기록"))
            .textRole(.secondary, emphasized: true)
            .padding(.top, 14)
            .padding(.bottom, 2)
        row(tr("Transcript", "대화")) {
            PlacePopUp(label: tr("Save transcripts to", "대화 저장 위치"), folderID: settings.transcriptFolderID) {
                settings.transcriptFolderID = $0.folderID
            }
        }
        if settings.makesSummaries(in: library) {
            row(tr("Summary", "요약")) {
                PlacePopUp(label: tr("Save summaries to", "요약 저장 위치"), folderID: settings.summaryFolderID) {
                    settings.summaryFolderID = $0.folderID
                }
            }
        }
        if library.folder(settings.transcriptFolderID) != nil || onlySummaries {
            fileNameRow($settings.fileName)
        }
    }

    /// The one switch for everything about plugins and summaries: the sidebar's Plugins page shows
    /// only while it is on.
    @ViewBuilder private var plugins: some View {
        @Bindable var settings = settings
        row(tr("Use plugins", "플러그인 사용"),
            note: tr("Summarize transcripts with a service you connect, or Ollama on this Mac.",
                     "연결한 서비스나 이 Mac의 Ollama로 대화 내용을 요약해요.")) {
            Toggle(tr("Use plugins", "플러그인 사용"), isOn: $settings.pluginsEnabled)
                .toggleStyle(PlainSwitch())
        }
        if settings.pluginsEnabled {
            ForEach(library.plugins) { plugin in
                addedPlugin(plugin)
            }
            ActionButton(tr("Add plugin", "플러그인 추가"), systemImage: "plus") {
                // Without one yet, the page itself is the list of kinds to add.
                navigation.page = .plugins
                if !library.plugins.isEmpty {
                    navigation.send(.new)
                }
            }
            .padding(.vertical, Space.medium)
        }
        // Nothing about summaries until a plugin passed its test and is on.
        let ready = library.plugins.filter(\.isReady)
        if settings.pluginsEnabled, let first = ready.first {
            let plugin = ready.first { $0.id == settings.summaryPluginID } ?? first
            row(tr("Automatic summary", "자동 요약"),
                note: tr("Default for unassigned notes. Individual meetings can override this.", "회의 미지정 기록에 적용돼요. 회의별 설정이 있으면 그쪽을 따라요.")) {
                SegmentedOrMenu(selection: $settings.summaryAuto, options: SummaryAuto.allCases, label: tr("Automatic summary", "자동 요약"),
                                compact: rowIsNarrow(autoRowWidth, english: 520, korean: 380)) { $0.title(.current) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { autoRowWidth = $0 }
            if settings.summaryAuto == .whenReady {
                row(tr("Wait for", "자동 요약 조건")) {
                    PopUpValue(label: tr("Wait for", "자동 요약 조건"), value: settings.summaryWait.title(.current), width: 220) {
                        ForEach(SummaryWait.allCases, id: \.self) { wait in
                            choice(wait.title(.current), on: wait == settings.summaryWait) { settings.summaryWait = wait }
                        }
                    }
                }
            }
            row(tr("Summary plugin", "요약 플러그인"),
                note: tr("Default plugin for summaries. You can pick a different one per note.", "기본 요약 플러그인이에요. 개별 기록에서도 변경할 수 있어요.")) {
                PopUpValue(label: tr("Summary plugin", "요약 플러그인"), value: plugin.name, width: 220) {
                    ForEach(ready) { other in
                        choice(other.name, on: other.id == plugin.id) { settings.summaryPluginID = other.id }
                    }
                }
            }
        }
    }

    /// A plugin added so far, and the way to it: turning plugins on shows something right here.
    private func addedPlugin(_ plugin: Plugin) -> some View {
        HStack(spacing: 10) {
            PluginMark(name: plugin.name, kind: plugin.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(plugin.name).textRole(.body).lineLimit(1)
                Text(plugin.state).textRole(.small).foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: Space.small)
            ActionButton(tr("Open", "열기"), kind: .quiet) {
                navigation.plugin = plugin.id
                navigation.page = .plugins
            }
            .accessibilityLabel(tr("Open \(plugin.name)", "\(plugin.name) 열기"))
        }
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private var model: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ModelCatalog.all) { model in
                VStack(spacing: 0) {
                    row(model.name, detail: detail(model), divided: false) {
                        modelControl(model)
                    }
                    if deletingModel == model.id {
                        InlineConfirm(question: tr("Delete it?", "삭제할까요?"),
                                      cancel: { deletingModel = nil },
                                      confirm: {
                                          models.delete(model.id)
                                          deletingModel = nil
                                      })
                            .padding(.bottom, Space.small)
                            .transition(Motion.reveal)
                    }
                }
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
        .animation(Motion.expand, value: deletingModel)
    }

    private static func deviceChanges(_ name: Notification.Name) -> some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
    }

    // MARK: Microphone

    /// The first choice follows System Settings › Sound.
    private var microphoneMenu: some View {
        let chosen = microphones.first { $0.id == settings.microphoneID }
        return PopUpValue(label: tr("Microphone", "마이크"), value: (chosen ?? systemMicrophone)?.name ?? tr("None", "없음"),
                          width: 240) {
            choice(tr("System default", "시스템 설정과 동일"), on: chosen == nil) { settings.microphoneID = nil }
            MenuDivider()
            ForEach(microphones) { microphone in
                choice(microphone.name, on: microphone.id == chosen?.id) { settings.microphoneID = microphone.id }
            }
        }
    }

    private func choice(_ title: String, on: Bool, pick: @escaping () -> Void) -> some View {
        MenuRow(title, trailing: on ? "checkmark" : nil, action: pick)
    }

    private func findMicrophones() {
        microphones = Microphone.connected
        systemMicrophone = Microphone.systemDefault
    }

    // MARK: Transcription

    /// "  Neural Engine · 2.0 GB". Where it has to wrap, all of it goes to the next line as one piece.
    private func detail(_ model: ModelInfo) -> String {
        let piece = (model.variant.map { "\($0) · " } ?? "· ") + model.size
        return (model.variant == nil ? " " : "  ") + piece.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    @ViewBuilder
    private func modelControl(_ model: ModelInfo) -> some View {
        if settings.modelID == model.id {
            if model.encoder != nil, let progress = neuralEngine.progress {
                bar(tr("Preparing · \(Int(progress * 100))%", "준비 중 · \(Int(progress * 100))%"), fraction: progress)
            } else if model.encoder != nil, neuralEngine.failed {
                HStack(spacing: 10) {
                    Text(tr("Couldn’t finish optimizing", "최적화에 실패했어요")).textRole(.secondary).foregroundStyle(Palette.failed)
                    ActionButton(tr("Retry", "다시 시도")) { neuralEngine.retry() }
                }
            } else if let download = models.downloading[model.id], !models.isInstalled(model.id) {
                bar(amount(download), fraction: download.fraction)
            } else {
                Text(tr("In use", "사용 중"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .frame(height: Metrics.control)
            }
        } else if let download = models.downloading[model.id] {
            bar(amount(download), fraction: download.fraction)
        } else if models.isInstalled(model.id) {
            HStack(spacing: Space.tight) {
                ActionButton(tr("Use", "사용")) { settings.modelID = model.id }
                // The GPU version's file stands in for the Neural Engine version's until that one is in.
                if !models.isNeeded(model.id, using: settings.modelID) {
                    MoreMenu {
                        MenuRow(tr("Delete", "삭제"), danger: true) { deletingModel = model.id }
                    }
                }
            }
        } else if models.stopped[model.id] != nil {
            HStack(spacing: 10) {
                Text(models.outOfSpace ? tr("Not enough free space", "저장 공간이 부족해요") : tr("Download stopped", "다운로드가 중단됐어요"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                ActionButton(tr("Retry", "다시 시도")) { models.download(model) }
            }
        } else {
            ActionButton(tr("Download", "다운로드")) { models.download(model) }
        }
    }

    /// "0.8 / 2.3 GB"
    private func amount(_ download: ModelStore.Download) -> String {
        String(format: "%.1f / %.1f GB", Double(download.received) / 1e9, Double(download.total) / 1e9)
    }

    private func bar(_ text: String, fraction: Double) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(text).textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary)
            ProgressBar(fraction: fraction).frame(width: 120)
        }
        .frame(minHeight: Metrics.control)
    }

    // MARK: Layout

    private static func open(_ address: String) {
        if let url = URL(string: address) {
            NSWorkspace.shared.open(url)
        }
    }

    private func row(_ title: String, detail: String = "", note: String? = nil, divided: Bool = true,
                     @ViewBuilder trailing: () -> some View) -> some View {
        // The control goes under the name where the two don't fit side by side.
        RowFit(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(title))\(Text(detail).foregroundStyle(Palette.secondary))").textRole(.body)
                if let note {
                    Text(note).textRole(.small).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            trailing()
        }
        .padding(.vertical, Space.small)
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .bottom) { Hairline().opacity(divided ? 1 : 0) }
    }

    /// Summaries are saved as files and transcripts aren't: the file name shown is a summary's.
    private var onlySummaries: Bool {
        library.folder(settings.transcriptFolderID) == nil && settings.makesSummaries(in: library)
            && library.folder(settings.summaryFolderID) != nil
    }

    private func fileNameRow(_ template: Binding<FileNameTemplate>) -> some View {
        let start = Calendar.current.date(bySettingHour: 11, minute: 5, second: 0, of: Date()) ?? Date()
        let example = FileNameRow.example(title: AppLanguage.current.untitledMeeting(start), mode: .inPerson,
                                          language: AppLanguage.current.rawValue, attendees: [])
        return FileNameRow(template: template, example: example, languageName: Languages.example(SpokenLanguage.auto),
                           ofSummary: onlySummaries)
            .overlay(alignment: .bottom) { Hairline() }
    }
}
