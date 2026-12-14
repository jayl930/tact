import AppKit
import AVFoundation
import Combine
import CoreGraphics
import DesignSystem
import ServiceManagement
import SwiftUI
import TactAudio
import TactCore

struct SettingsPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(\.appActions) private var actions
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var microphones: [Microphone] = []
    @State private var systemMicrophone: Microphone?
    @State private var choosingMicrophone = false
    @AppStorage("askedForSystemAudio") private var askedForSystemAudio = false

    var body: some View {
        @Bindable var settings = settings
        ColumnPage(title: Page.settings.title) {
            VStack(alignment: .leading, spacing: Space.large) {
                section(tr("General", "일반")) {
                    row(tr("Appearance", "화면 모드")) {
                        Segmented(selection: $settings.appearance, options: AppSettings.Appearance.allCases) { $0.title }
                    }
                    row(tr("App language", "앱 언어")) {
                        Segmented(selection: $settings.appLanguage, options: AppLanguage.allCases) { $0.title }
                    }
                    row(tr("Record shortcut", "녹음 단축키")) {
                        value("⌥⇧R", kerning: 1)
                    }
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
                }

                section(tr("Recording", "녹음")) {
                    row(tr("Microphone", "마이크")) { microphoneMenu }
                    row(tr("Clean up voice", "소음 억제"),
                        note: tr("For noisy rooms. Other apps get quieter.", "시끄러운 곳에서만 켜세요. 다른 앱 소리가 작아져요.")) {
                        Segmented(selection: $settings.voiceCleanup, options: AppSettings.VoiceCleanup.allCases) { $0.title }
                    }
                    row(tr("System audio", "시스템 오디오"), note: tr("Needed for online and hybrid meetings.", "온라인·하이브리드 회의에 필요해요.")) {
                        if CGPreflightScreenCaptureAccess() {
                            Text(tr("Allowed", "허용됨")).textRole(.secondary).foregroundStyle(Palette.secondary)
                        } else {
                            ActionButton(tr("Allow…", "허용…"), action: allowSystemAudio)
                        }
                    }
                    row(tr("Keep audio", "오디오 보관"), note: tr("Transcripts are never deleted.", "회의록은 삭제되지 않아요.")) {
                        Segmented(selection: $settings.keepRecordings, options: AppSettings.KeepRecordings.allCases) { $0.title }
                    }
                    fileNameRow($settings.fileName)
                }

                section(tr("Transcription", "텍스트 변환")) {
                    ForEach(ModelCatalog.all) { model in
                        row(model.name, detail: " · \(model.size)", note: note(model)) {
                            modelControl(model)
                        }
                    }
                    replaceWords($settings.termReplacements)
                }

                section(tr("About", "정보")) {
                    row("Tact \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                        ActionButton(tr("Check for updates", "업데이트 확인")) { actions.checkForUpdates() }
                    }
                }
            }
        }
        .onAppear(perform: findMicrophones)
        // Microphones come and go while the page is open.
        .onReceive(Self.deviceChanges(AVCaptureDevice.wasConnectedNotification)) { _ in findMicrophones() }
        .onReceive(Self.deviceChanges(AVCaptureDevice.wasDisconnectedNotification)) { _ in findMicrophones() }
    }

    private static func deviceChanges(_ name: Notification.Name) -> some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
    }

    /// macOS asks only once. After that the switch is in System Settings.
    private func allowSystemAudio() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        if askedForSystemAudio, let url {
            NSWorkspace.shared.open(url)
        } else {
            askedForSystemAudio = true
            CGRequestScreenCaptureAccess()
        }
    }

    // MARK: Microphone

    /// The first choice follows System Settings › Sound.
    private var microphoneMenu: some View {
        let chosen = microphones.first { $0.id == settings.microphoneID }
        return Button { choosingMicrophone.toggle() } label: {
            value((chosen ?? systemMicrophone)?.name ?? tr("None", "없음"))
        }
        .buttonStyle(.pressable)
        .fixedSize()
        .tactMenu(isPresented: $choosingMicrophone, width: 240) { _ in
            choice(tr("Same as the Mac", "Mac 설정과 동일"), on: chosen == nil) { settings.microphoneID = nil }
            MenuDivider()
            ForEach(microphones) { microphone in
                choice(microphone.name, on: microphone.id == chosen?.id) { settings.microphoneID = microphone.id }
            }
        }
        .accessibilityLabel(tr("Microphone", "마이크"))
    }

    private func choice(_ title: String, on: Bool, pick: @escaping () -> Void) -> some View {
        MenuRow(title, trailing: on ? "checkmark" : nil, action: pick)
    }

    private func findMicrophones() {
        microphones = Microphone.connected
        systemMicrophone = Microphone.systemDefault
    }

    // MARK: Transcription

    private func note(_ model: ModelInfo) -> String {
        model.isRecommended
            ? tr("Recommended. Most accurate.", "가장 정확해요 (권장)")
            : tr("Fastest. Less accurate.", "더 가볍고 빨라요. 정확도는 조금 낮아요.")
    }

    @ViewBuilder
    private func modelControl(_ model: ModelInfo) -> some View {
        if settings.modelID == model.id {
            HStack(spacing: 6) {
                Circle().fill(Palette.on).frame(width: 8, height: 8)
                Text(tr("In use", "사용 중")).textRole(.secondary)
            }
        } else if models.isInstalled(model.id) {
            ActionButton(tr("Use", "사용")) { settings.modelID = model.id }
        } else if let download = models.downloading[model.id] {
            VStack(alignment: .trailing, spacing: 5) {
                Text("\(Int(download.fraction * 100))%").textRole(.secondary).monospacedDigit().foregroundStyle(Palette.secondary)
                ProgressBar(fraction: download.fraction).frame(width: 120)
            }
        } else if models.stopped[model.id] != nil {
            HStack(spacing: 10) {
                Text(models.outOfSpace ? tr("Not enough free space.", "저장 공간이 부족해요.") : tr("Download stopped.", "다운로드가 중단됐어요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                ActionButton(tr("Retry", "다시 시도")) { models.download(model) }
            }
        } else {
            ActionButton(tr("Download", "다운로드")) { models.download(model) }
        }
    }

    private func replaceWords(_ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr("Replace words", "단어 바꾸기")).textRole(.body)
            Text(tr("One per line, like 엘엘엠 → LLM. Applied to new transcripts.", "한 줄에 하나씩 입력해 주세요. 예: 엘엘엠 → LLM. 새 회의록부터 적용돼요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
            TextEditor(text: text)
                .textRole(.secondary)
                .scrollContentBackground(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .padding(6)
                .frame(height: 96)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 6))
                .padding(.top, 8)
                .accessibilityLabel(tr("Replace words", "단어 바꾸기"))
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    // MARK: Layout

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).textRole(.section).padding(.bottom, Space.small)
            content()
        }
    }

    private func row(_ title: String, detail: String = "", note: String? = nil, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(title))\(Text(detail).foregroundStyle(Palette.secondary))").textRole(.body)
                if let note {
                    Text(note).textRole(.small).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.vertical, Space.small)
        .frame(minHeight: Metrics.formRow)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// For recordings made without a meeting; each meeting has its own on the Meetings page.
    private func fileNameRow(_ template: Binding<FileNameTemplate>) -> some View {
        let start = Calendar.current.date(bySettingHour: 11, minute: 5, second: 0, of: Date()) ?? Date()
        let example = FileNameEditor.example(title: AppLanguage.current.untitledMeeting(start), mode: .inPerson,
                                             language: Languages.supported[0], attendees: [])
        return VStack(alignment: .leading, spacing: Space.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("File name", "파일 이름")).textRole(.body)
                Text(tr("For recordings without a meeting. A meeting can have its own.", "회의 없이 녹음할 때 써요. 회의마다 따로 정할 수도 있어요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
            }
            FileNameEditor(template: template, example: example, languageName: Languages.name(Languages.supported[0]))
        }
        .padding(.vertical, Space.medium)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func value(_ text: String, kerning: CGFloat = 0) -> some View {
        Text(text)
            .textRole(.secondary)
            .kerning(kerning)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}

/// A switch in the app's own black and white instead of the system's accent color.
private struct PlainSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Palette.on : Palette.control)
                .frame(width: 34, height: 20)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Palette.background).frame(width: 16, height: 16).padding(2)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
