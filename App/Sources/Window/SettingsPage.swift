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
                Text("Settings").font(.system(size: 20, weight: .semibold))

                section("General") {
                    row("Appearance") {
                        segmented($settings.appearance, AppSettings.Appearance.allCases) { $0.title }
                    }
                    row("Record shortcut") {
                        Text("⌥⇧R").font(.system(size: 12)).kerning(1).foregroundStyle(Palette.secondary)
                    }
                    row("Open at login") {
                        Toggle("", isOn: $openAtLogin)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: openAtLogin) { _, on in
                                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                            }
                    }
                }

                section("Recording") {
                    row("Clean up voice", note: "Removes echo and noise. Never used for online meetings, so remote people hear you as you are. Off is best for big rooms.") {
                        segmented($settings.voiceCleanup, AppSettings.VoiceCleanup.allCases) { $0.title }
                    }
                    row("System audio", note: "Needed for online and hybrid meetings.") {
                        if CGPreflightScreenCaptureAccess() {
                            Text("Allowed").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        } else {
                            PlainButton("Allow…") {
                                CGRequestScreenCaptureAccess()
                            }
                        }
                    }
                    row("Keep recordings", note: "Audio is deleted after this. Transcripts are always kept.") {
                        segmented($settings.keepRecordings, AppSettings.KeepRecordings.allCases) { $0.title }
                    }
                }

                section("Transcription") {
                    ForEach(ModelCatalog.all) { model in
                        row("\(model.name) · \(model.size)", note: model.note) {
                            modelControl(model)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Languages").font(.system(size: 13))
                        Text("Only these show up in the popover.").font(.system(size: 11)).foregroundStyle(Palette.secondary)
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
                                        .accessibilityLabel("Remove \(Languages.name(code))")
                                    }
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(Palette.tile, in: Capsule())
                            }
                            Menu("Add language") {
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
                        Text("Replace words").font(.system(size: 13))
                        Text("One per line, like 엘엘엠 → LLM. Applied to new transcripts.")
                            .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        TextEditor(text: $settings.termReplacements)
                            .font(.system(size: 12))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 96)
                            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel("Replace words")
                    }
                    .padding(.vertical, 10)
                }

                section("About") {
                    row("Tact \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                        PlainButton("Check for updates") { actions.checkForUpdates() }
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
            Text("In use").font(.system(size: 12)).foregroundStyle(Palette.secondary)
        } else if models.isInstalled(model.id) {
            PlainButton("Use") { settings.modelID = model.id }
        } else if models.downloading[model.id] != nil {
            ProgressView().controlSize(.small)
        } else {
            PlainButton("Download") { models.download(model) }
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
