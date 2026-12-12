import DesignSystem
import SwiftUI

/// First launch: installs the speaker models and one transcription model, next to a dimmed sidebar.
/// The rest of the window opens once both are installed.
struct SetupPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("Set up Tact", "Tact 설정하기")).font(.system(size: 22, weight: .semibold)).kerning(-0.3)
                Text(tr("Tact transcribes on this Mac. Download two models once. After that it works offline, and your meetings never leave the Mac.",
                        "변환은 모두 이 Mac에서 합니다. 모델 두 개를 한 번만 받으면 인터넷 없이 쓸 수 있고, 회의 내용은 Mac 밖으로 나가지 않습니다."))
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                HStack {
                    Text(tr("Models", "모델")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if !started {
                        let size = ModelCatalog.info(settings.modelID).size
                        Text(tr("\(size) in total", "모두 \(size)")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                }
                .padding(.top, 26)
                Rectangle().fill(Palette.hairline).frame(height: 1).padding(.top, 10).padding(.bottom, 4)

                row(title: tr("Speaker models", "화자 모델"), note: tr("Tell voices apart. Always installed.", "목소리를 구분합니다. 항상 설치됩니다.")) {
                    Image(systemName: "person.2").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                } trailing: {
                    state(installed: models.speakerModelsInstalled, progress: models.speakerProgress,
                          failed: models.speakerFailed, size: "21 MB") { models.installSpeakerModels() }
                }

                Text(tr("Transcription, pick one", "변환 모델, 하나를 고르세요"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 28)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                ForEach(ModelCatalog.all) { model in
                    modelRow(model)
                }

                HStack(spacing: 12) {
                    Spacer()
                    if failed {
                        Text(tr("Check your connection, then retry.", "인터넷 연결을 확인하고 다시 시도하세요."))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondary)
                    }
                    if !started {
                        downloadButton
                    }
                }
                .frame(minHeight: 28)
                .padding(.top, 10)
            }
            .frame(maxWidth: 504, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 56)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Text(tr("The rest of Tact opens when both are installed.", "둘 다 설치되면 Tact의 나머지 화면이 열립니다."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .padding(.bottom, 28)
        }
    }

    private var failed: Bool { models.speakerFailed || models.failed.contains(settings.modelID) }

    /// Downloading or stopped halfway: the choice is made, so the Download button and the other model step back.
    private var started: Bool {
        failed || models.speakerProgress != nil || models.downloading[settings.modelID] != nil
    }

    private var downloadButton: some View {
        Button {
            if !models.speakerModelsInstalled {
                models.installSpeakerModels()
            }
            if !models.isInstalled(settings.modelID) {
                models.download(ModelCatalog.info(settings.modelID))
            }
        } label: {
            Text(tr("Download", "받기"))
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(Palette.faint, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.outline, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func modelRow(_ model: ModelInfo) -> some View {
        let chosen = settings.modelID == model.id
        return row(title: model.name, note: model.note) {
            Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 14))
                .foregroundStyle(chosen ? Palette.text : Palette.off)
        } trailing: {
            state(installed: models.isInstalled(model.id), progress: models.downloading[model.id],
                  failed: models.failed.contains(model.id), size: model.size) { models.download(model) }
        }
        .contentShape(Rectangle())
        .opacity(started && !chosen ? 0.35 : 1)
        .onTapGesture { pick(model) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { pick(model) }
    }

    private func pick(_ model: ModelInfo) {
        guard !started else {
            return
        }
        settings.modelID = model.id
    }

    private func row(
        title: String,
        note: String,
        @ViewBuilder leading: () -> some View,
        @ViewBuilder trailing: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            leading().frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            trailing()
        }
        .frame(height: 46)
    }

    /// What a model's row says on the right: its size, how far it is, that it stopped, or that it is in place.
    @ViewBuilder
    private func state(installed: Bool, progress: Double?, failed: Bool, size: String, retry: @escaping () -> Void) -> some View {
        Group {
            if installed {
                HStack(spacing: 6) {
                    Text(tr("Installed", "설치됨"))
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.text)
                }
            } else if let progress {
                VStack(alignment: .trailing, spacing: 5) {
                    Text("\(Int(progress * 100))%").monospacedDigit()
                    ProgressBar(fraction: progress).frame(width: 120)
                }
            } else if failed {
                HStack(spacing: 6) {
                    Text(tr("Download stopped.", "받기가 중단됐습니다."))
                    Button(action: retry) {
                        Text(tr("Retry", "다시 시도")).foregroundStyle(Palette.text).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text(size)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.secondary)
    }
}
