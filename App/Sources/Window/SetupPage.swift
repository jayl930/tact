import DesignSystem
import SwiftUI
import TactCore

/// First launch: installs the speaker models and one transcription model, next to a dimmed sidebar.
/// The rest of the window opens once both are installed.
struct SetupPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("Set up Tact", "시작하기")).font(.system(size: 22, weight: .semibold)).kerning(-0.3)
                Text(tr("Tact transcribes on this Mac. Download two models once. After that it works offline, and your meetings never leave the Mac.",
                        "Tact는 Mac 안에서 음성을 텍스트로 변환해요. 처음 한 번만 모델을 내려받으면 인터넷 없이도 쓸 수 있고, 회의 내용은 외부로 전송되지 않아요."))
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                // Picked from the Mac's language at first launch; this is the first place to change it.
                HStack {
                    Text(tr("Language", "언어")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Segmented(selection: $settings.appLanguage, options: AppLanguage.allCases, fills: true) { $0.title }
                        .frame(width: 180)
                }
                .padding(.top, 26)
                Rectangle().fill(Palette.hairline).frame(height: 1).padding(.top, 10)
                Text(tr("Picked from your Mac. You can change it later in Settings.", "Mac의 언어에 맞춰 선택했어요. 설정에서 언제든 바꿀 수 있어요."))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, 8)

                HStack {
                    Text(tr("Models", "모델")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if !started {
                        let size = ModelCatalog.info(settings.modelID).size
                        Text(tr("\(size) in total", "총 \(size)")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                }
                .padding(.top, 26)
                Rectangle().fill(Palette.hairline).frame(height: 1).padding(.top, 10).padding(.bottom, 4)

                row(
                    title: tr("Speaker models", "참석자 구분 모델"),
                    note: tr("Tell voices apart. Always installed.", "참석자 목소리를 구분할 때 필요해요 (필수)")
                ) {
                    Image(systemName: "person.2").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                } trailing: {
                    state(
                        installed: models.speakerModelsInstalled,
                        progress: models.speakerProgress.map { ("\(Int($0 * 100))%", $0) },
                        stopped: models.speakerFailed ? 0 : nil,
                        size: "21 MB"
                    ) { models.installSpeakerModels() }
                }

                Text(tr("Transcription, pick one", "변환 모델 (하나 선택)"))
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
                    if let footnote {
                        Text(footnote)
                            .font(.system(size: 11))
                            .monospacedDigit()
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
            Text(tr("The rest of Tact opens when both are installed.", "모델 설치가 끝나면 다른 메뉴를 쓸 수 있어요."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .padding(.bottom, 28)
        }
    }

    private var failed: Bool { models.speakerFailed || models.stopped[settings.modelID] != nil }

    /// How long the download still takes, or what to do when it stopped.
    private var footnote: String? {
        if failed, models.outOfSpace {
            return tr("There isn't enough free space. Free some up, then retry.", "저장 공간이 부족해요. 공간을 비운 뒤 다시 시도해 주세요.")
        }
        if failed {
            return (models.stopped[settings.modelID]?.received ?? 0) > 0
                ? tr("Check your connection. Retry picks up where it stopped.", "인터넷 연결을 확인해 주세요. 다시 시도하면 중단된 곳부터 이어받아요.")
                : tr("Check your connection, then retry.", "인터넷 연결을 확인하고 다시 시도해 주세요.")
        }
        guard let seconds = models.downloading[settings.modelID]?.secondsLeft else {
            return nil
        }
        let minutes = max(1, Int((seconds / 60).rounded()))
        return tr("About \(minutes) min left", "약 \(minutes)분 남음")
    }

    /// Downloading or stopped halfway: the choice is made, so the Download button and the other model step back.
    private var started: Bool {
        failed || downloading
    }

    /// Only a download in progress holds the choice; after one stops (say, for lack of space) the
    /// other model can still be picked.
    private var downloading: Bool {
        models.speakerProgress != nil || models.downloading[settings.modelID] != nil
    }

    private var downloadButton: some View {
        OutlineButton(tr("Download", "다운로드")) {
            if !models.speakerModelsInstalled {
                models.installSpeakerModels()
            }
            if !models.isInstalled(settings.modelID) {
                models.download(ModelCatalog.info(settings.modelID))
            }
        }
    }

    private func modelRow(_ model: ModelInfo) -> some View {
        let chosen = settings.modelID == model.id
        return row(
            title: model.isRecommended ? model.name : "Nano",
            tag: model.isRecommended ? tr("Recommended", "권장") : nil,
            note: model.isRecommended
                ? tr("Most accurate. Best for long meetings.", "가장 정확해요. 긴 회의에 추천해요.")
                : tr("Smaller and faster, a little less accurate.", "더 가볍고 빨라요. 정확도는 조금 낮아요.")
        ) {
            Image(systemName: chosen ? "circle.inset.filled" : "circle")
                .font(.system(size: 14))
                .foregroundStyle(chosen ? Palette.text : Palette.off)
        } trailing: {
            state(
                installed: models.isInstalled(model.id),
                progress: models.downloading[model.id].map { (amount($0, of: model), $0.fraction) },
                stopped: models.stopped[model.id]?.fraction,
                size: model.size
            ) { models.download(model) }
        }
        .contentShape(Rectangle())
        .opacity(downloading && !chosen ? 0.35 : 1)
        .onTapGesture { pick(model) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { pick(model) }
    }

    /// "874 MB of 2.3 GB"
    private func amount(_ download: ModelStore.Download, of model: ModelInfo) -> String {
        let megabytes = Double(download.received) / 1_000_000
        let done = megabytes < 1_000 ? "\(Int(megabytes)) MB" : String(format: "%.1f GB", megabytes / 1_000)
        return tr("\(done) of \(model.size)", "\(done) / \(model.size)")
    }

    private func pick(_ model: ModelInfo) {
        guard !downloading else {
            return
        }
        settings.modelID = model.id
    }

    private func row(
        title: String,
        tag: String? = nil,
        note: String,
        @ViewBuilder leading: () -> some View,
        @ViewBuilder trailing: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            leading().frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title)
                    if let tag {
                        Text(tag).foregroundStyle(Palette.secondary)
                    }
                }
                .font(.system(size: 13))
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            trailing()
        }
        .frame(height: 46)
    }

    /// What a model's row says on the right: its size, how far it is, that it stopped, or that it is in place.
    @ViewBuilder
    private func state(
        installed: Bool,
        progress: (text: String, fraction: Double)?,
        stopped: Double?,
        size: String,
        retry: @escaping () -> Void
    ) -> some View {
        Group {
            if installed {
                HStack(spacing: 6) {
                    Text(tr("Installed", "설치됨"))
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.text)
                }
            } else if let progress {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(progress.text).monospacedDigit()
                    ProgressBar(fraction: progress.fraction).frame(width: 120)
                }
            } else if let stopped {
                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(tr("Download stopped.", "다운로드가 중단됐어요."))
                        Button(action: retry) {
                            Text(tr("Retry", "다시 시도")).foregroundStyle(Palette.text).contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                    }
                    if stopped > 0 {
                        ProgressBar(fraction: stopped, color: Palette.off).frame(width: 120)
                    }
                }
            } else {
                Text(size)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.secondary)
    }
}
