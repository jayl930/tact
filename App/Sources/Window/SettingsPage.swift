import AppKit
import CoreGraphics
import DesignSystem
import ServiceManagement
import SwiftUI
import TactCore

struct SettingsPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(\.appActions) private var actions
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text(tr("Settings", "설정")).font(.system(size: 20, weight: .semibold))

                section(tr("General", "일반")) {
                    row(tr("Appearance", "화면 모드")) {
                        segmented($settings.appearance, AppSettings.Appearance.allCases) { $0.title }
                    }
                    row(tr("App language", "앱 언어")) {
                        segmented($settings.appLanguage, AppLanguage.allCases) { $0.title }
                    }
                    row(tr("Record shortcut", "녹음 단축키")) {
                        Text("⌥⇧R").font(.system(size: 12)).kerning(1).foregroundStyle(Palette.secondary)
                    }
                    row(tr("Open at login", "로그인할 때 열기")) {
                        Toggle("", isOn: $openAtLogin)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: openAtLogin) { _, on in
                                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                            }
                    }
                }

                section(tr("Recording", "녹음")) {
                    row(tr("Clean up voice", "목소리 다듬기"), note: tr("Removes echo and noise. Never used for online meetings, so remote people hear you as you are. Off is best for big rooms.", "울림과 잡음을 줄입니다. 온라인 회의에는 쓰지 않으므로 상대방에게는 원래 목소리가 들립니다. 큰 회의실에서는 끄는 편이 좋습니다.")) {
                        segmented($settings.voiceCleanup, AppSettings.VoiceCleanup.allCases) { $0.title }
                    }
                    row(tr("System audio", "시스템 오디오"), note: tr("Needed for online and hybrid meetings.", "온라인·하이브리드 회의에 필요합니다.")) {
                        if CGPreflightScreenCaptureAccess() {
                            Text(tr("Allowed", "허용됨")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        } else {
                            PlainButton(tr("Allow…", "허용…")) {
                                CGRequestScreenCaptureAccess()
                            }
                        }
                    }
                    row(tr("Keep recordings", "녹음 보관"), note: tr("Audio is deleted after this. Transcripts are always kept.", "이 기간이 지나면 오디오를 삭제합니다. 회의록은 계속 남습니다.")) {
                        segmented($settings.keepRecordings, AppSettings.KeepRecordings.allCases) { $0.title }
                    }
                }

                section(tr("Transcription", "변환")) {
                    ForEach(ModelCatalog.all) { model in
                        row("\(model.name) · \(model.size)", note: model.note) {
                            modelControl(model)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("Languages", "언어")).font(.system(size: 13))
                        Text(tr("Only these show up in the popover.", "메뉴 막대에는 이 언어만 나옵니다.")).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        FlowLayout(spacing: 6) {
                            ForEach(settings.languages, id: \.self) { code in
                                HStack(spacing: 6) {
                                    Text(Languages.name(code)).font(.system(size: 12))
                                    if settings.languages.count > 1 {
                                        Button { settings.languages.removeAll { $0 == code } } label: {
                                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Palette.secondary)
                                        .accessibilityLabel(tr("Remove \(Languages.name(code))", "\(Languages.name(code)) 제거"))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(Palette.tile, in: Capsule())
                            }
                            Menu(tr("Add language", "언어 추가")) {
                                ForEach(Languages.supported.filter { !settings.languages.contains($0) }, id: \.self) { code in
                                    Button(Languages.name(code)) { settings.languages.append(code) }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .font(.system(size: 12))
                        }
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("Replace words", "단어 바꾸기")).font(.system(size: 13))
                        Text(tr("One per line, like 엘엘엠 → LLM. Applied to new transcripts.", "한 줄에 하나씩 적습니다. 예: 엘엘엠 → LLM. 새 회의록부터 적용됩니다."))
                            .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        TextEditor(text: $settings.termReplacements)
                            .font(.system(size: 12))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 96)
                            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel(tr("Replace words", "단어 바꾸기"))
                    }
                    .padding(.vertical, 10)
                }

                section(tr("About", "정보")) {
                    row("Tact \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                        PlainButton(tr("Check for updates", "업데이트 확인")) { actions.checkForUpdates() }
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(28)
        }
    }

    @ViewBuilder
    private func modelControl(_ model: ModelInfo) -> some View {
        if settings.modelID == model.id {
            Text(tr("In use", "사용 중")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
        } else if models.isInstalled(model.id) {
            PlainButton(tr("Use", "사용")) { settings.modelID = model.id }
        } else if models.downloading[model.id] != nil {
            ProgressView().controlSize(.small)
        } else if models.failed.contains(model.id) {
            HStack(spacing: 10) {
                Text(tr("Download stopped.", "받기가 중단됐습니다.")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                PlainButton(tr("Retry", "다시 시도")) { models.download(model) }
            }
        } else {
            PlainButton(tr("Download", "받기")) { models.download(model) }
        }
    }

    private func section(_ title: String, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary).padding(.top, 4)
            }
            content()
        }
    }

    private func row(_ title: String, note: String? = nil, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13))
                if let note {
                    Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            trailing()
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func segmented<T: Hashable>(_ selection: Binding<T>, _ options: [T], title: @escaping (T) -> String) -> some View {
        Picker("", selection: selection) {
            ForEach(options, id: \.self) { Text(title($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}
