import DesignSystem
import SwiftUI

/// First launch: installs the speaker models and one transcription model. Shown instead of the
/// rest of the window until both are installed.
struct SetupPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Set up Tact", "Tact 설정하기")).font(.system(size: 22, weight: .semibold))
                Text(tr("Tact transcribes on this Mac. Download two models once; after that it works without internet, and your meetings never leave the Mac.", "변환은 모두 이 Mac에서 합니다. 모델 두 개를 한 번만 받으면 인터넷 없이 쓸 수 있고, 회의 내용은 Mac 밖으로 나가지 않습니다."))
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            step(1, title: tr("Speaker models · 21 MB", "화자 모델 · 21 MB"), note: tr("Tell voices apart, so the transcript shows who said what. Required.", "목소리를 구분해 누가 말했는지 보여 줍니다. 꼭 필요합니다.")) {
                if models.speakerModelsInstalled {
                    installed
                } else if let progress = models.speakerProgress {
                    progressView(progress)
                } else {
                    PlainButton(tr("Download", "받기")) { models.installSpeakerModels() }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                stepHeader(2, title: tr("Transcription model", "변환 모델"), note: tr("Turns speech into text. Pick one; you can change it later in Settings.", "말을 글로 바꿉니다. 하나를 고르세요. 나중에 설정에서 바꿀 수 있습니다."))
                ForEach(ModelCatalog.all) { model in
                    modelRow(model)
                }
            }

            if let error = models.lastError {
                Text(error).font(.system(size: 12)).foregroundStyle(Palette.warning)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func modelRow(_ model: ModelInfo) -> some View {
        let chosen = settings.modelID == model.id
        return HStack(spacing: 12) {
            Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 14))
                .foregroundStyle(chosen ? Palette.text : Palette.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.name) · \(model.size)").font(.system(size: 13))
                Text(model.note).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            if models.isInstalled(model.id) {
                installed
            } else if let progress = models.downloading[model.id] {
                progressView(progress)
            } else {
                PlainButton(tr("Download", "받기")) { pick(model) }
            }
        }
        .padding(12)
        .background(Palette.tile.opacity(chosen ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { settings.modelID = model.id }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { pick(model) }
    }

    /// Makes the model the one in use, downloading it first if needed.
    private func pick(_ model: ModelInfo) {
        settings.modelID = model.id
        if !models.isInstalled(model.id) {
            models.download(model)
        }
    }

    private func step(_ number: Int, title: String, note: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 16) {
            stepHeader(number, title: title, note: note)
            Spacer()
            trailing()
        }
    }

    private func stepHeader(_ number: Int, title: String, note: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(Palette.tile, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(note).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var installed: some View {
        Label("Installed", systemImage: "checkmark")
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondary)
    }

    private func progressView(_ fraction: Double) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: fraction).frame(width: 90)
            Text("\(Int(fraction * 100))%").font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondary)
        }
    }
}
