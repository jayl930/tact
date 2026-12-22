import DesignSystem
import SwiftUI
import TactCore

/// First launch: installs the speaker models and one transcription model, next to a dimmed sidebar.
/// The rest of the window opens once both are installed, and for the Neural Engine prepared. While they
/// download the first time, `SetupIntro` takes the page.
struct SetupPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(NeuralEngineStore.self) private var neuralEngine
    /// Opens the rest of the window, from the intro.
    let finish: () -> Void
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            if showsIntro {
                SetupIntro(height: height - 68, skip: skip) { introStatus }
                    .padding(EdgeInsets(top: 40, leading: 28, bottom: 28, trailing: 28))
                    .frame(maxWidth: .infinity)
            } else {
                setup
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }

    private var setup: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 0) {
            Text(tr("Set up Tact", "시작하기"))
                .font(.system(size: 22, weight: .semibold))
                .padding(.bottom, 6)
            Text(tr("Tact transcribes on this Mac. Download two models once. After that it works offline, and your meetings never leave the Mac.",
                    "Tact는 Mac 안에서 음성을 텍스트로 변환해요. 처음 한 번만 모델을 내려받으면 인터넷 없이도 쓸 수 있고, 회의 내용은 외부로 전송되지 않아요."))
                .textRole(.body)
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Picked from the Mac's language at first launch; this is the first place to change it.
            line {
                Text(tr("Language", "언어")).textRole(.section)
            } trailing: {
                Segmented(selection: $settings.appLanguage, options: AppLanguage.allCases, fills: true) { $0.title }
                    .frame(width: 180)
            }
            .padding(.top, 28)

            line {
                Text(tr("Speaker models", "참석자 구분 모델")).textRole(.section)
            } trailing: {
                speakerState.textRole(.secondary).foregroundStyle(Palette.secondary)
            }
            .padding(.top, 10)

            Text(tr("Transcription model", "변환 모델"))
                .textRole(.section)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
                .overlay(alignment: .bottom) { Hairline() }
                .padding(.top, 22)
            Text(ModelCatalog.gpu.name)
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.top, 12)
            HStack(spacing: 10) {
                ForEach(ModelCatalog.all) { model in
                    tile(model)
                }
            }
            .padding(.top, 8)

            action.padding(.top, 22)
        }
        // One centered column, as wide as the board's, at any window width.
        .frame(maxWidth: 524, alignment: .leading)
        .padding(EdgeInsets(top: 64, leading: 28, bottom: 28, trailing: 28))
        .frame(maxWidth: .infinity)
    }

    // MARK: Intro

    /// Once a download starts, until the cards were skipped or seen to the end. Out of space, the page
    /// itself is back: a smaller model may fit.
    private var showsIntro: Bool {
        !settings.introSeen && !models.outOfSpace
            // Between the last download and the preparing, and after that failed, all is installed.
            && (running || stopped || (models.isInstalled(chosen.id) && models.speakerModelsInstalled))
    }

    private func skip() {
        guard !models.isReady(modelID: chosen.id) else {
            return finish()
        }
        settings.introSeen = true
    }

    /// The download as below, except that the end waits for a click: a card may still be being read.
    @ViewBuilder private var introStatus: some View {
        if models.isReady(modelID: chosen.id) {
            HStack {
                Text(tr("Tact is ready", "이제 Tact를 쓸 수 있어요")).textRole(.body).foregroundStyle(Palette.secondary)
                Spacer()
                ActionButton(tr("Get started", "시작하기"), kind: .primary, action: finish)
            }
            .frame(minHeight: 36)
        } else {
            action
        }
    }

    private var chosen: ModelInfo { ModelCatalog.info(settings.modelID) }

    // MARK: Speaker models

    @ViewBuilder
    private var speakerState: some View {
        if models.speakerModelsInstalled {
            HStack(spacing: 6) {
                Text(tr("Installed", "설치됨"))
                Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.text)
            }
        } else if let progress = models.speakerProgress {
            Text("\(Int(progress * 100))%").monospacedDigit().numberRoll(Int(progress * 100))
        } else {
            Text("21 MB")
        }
    }

    // MARK: Model

    private func tile(_ model: ModelInfo) -> some View {
        let picked = model.id == chosen.id
        return Button {
            settings.modelID = model.id
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.isRecommended ? tr("Recommended", "권장") : " ")
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
                Text(model.shortName).font(.system(size: 13.5, weight: .semibold))
                Text(model.size).textRole(.secondary).foregroundStyle(Palette.secondary).padding(.top, 3)
            }
            .padding(EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14))
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .leading)
            .background(picked ? Palette.faint : .clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Palette.text.opacity(picked ? 0.55 : 0.12), lineWidth: picked ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!running)
        .opacity(running && !picked ? 0.35 : 1)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    // MARK: Download

    /// The choice is made once a download or the preparing runs.
    private var running: Bool {
        models.speakerProgress != nil || models.downloading[chosen.id] != nil || neuralEngine.isPreparing
            || models.isReady(modelID: chosen.id)
    }

    private var stopped: Bool { models.speakerFailed || models.stopped[chosen.id] != nil }

    @ViewBuilder
    private var action: some View {
        if models.isReady(modelID: chosen.id) {
            Text(tr("Tact is ready", "이제 Tact를 쓸 수 있어요"))
                .textRole(.body)
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 36)
        } else if neuralEngine.failed, models.isInstalled(chosen.id) {
            retry(tr("Couldn’t prepare it", "준비하지 못했어요")) { neuralEngine.prepare() }
        } else if neuralEngine.isPreparing || (models.isInstalled(chosen.id) && models.speakerModelsInstalled) {
            progress(tr("Preparing for this Mac", "이 Mac에 맞게 준비 중"), tr("About a minute", "1분 정도"),
                     fraction: neuralEngine.progress ?? 0)
        } else if let download = models.downloading[chosen.id] {
            progress(tr("Downloading · \(amount(download))", "다운로드 중 · \(amount(download))"), timeLeft(download),
                     fraction: download.fraction)
        } else if models.speakerProgress != nil {
            progress(tr("Downloading", "다운로드 중"), nil, fraction: 0)
        } else if stopped {
            retry(models.outOfSpace ? tr("Not enough free space", "저장 공간이 부족해요") : tr("Download stopped", "다운로드가 중단됐어요")) {
                start()
            }
        } else {
            Button(action: start) {
                Text(tr("Download · \(chosen.size)", "다운로드 · \(chosen.size)"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(Palette.faint, in: Capsule())
                    .overlay { Capsule().strokeBorder(Palette.outline, lineWidth: 1.5) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
        }
    }

    private func start() {
        if !models.speakerModelsInstalled {
            models.installSpeakerModels()
        }
        if !models.isInstalled(chosen.id) {
            models.download(chosen)
        }
    }

    private func progress(_ text: String, _ trailing: String?, fraction: Double) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(text)
                Spacer()
                if let trailing {
                    Text(trailing)
                }
            }
            .textRole(.secondary)
            .monospacedDigit()
            .foregroundStyle(Palette.secondary)
            ProgressBar(fraction: fraction)
        }
        .frame(minHeight: 36)
    }

    private func retry(_ text: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(text).textRole(.secondary).foregroundStyle(Palette.secondary)
            Spacer()
            ActionButton(tr("Retry", "다시 시도"), action: action)
        }
        .frame(minHeight: 36)
    }

    /// "0.8 / 2.0 GB"
    private func amount(_ download: ModelStore.Download) -> String {
        String(format: "%.1f / %.1f GB", Double(download.received) / 1e9, Double(download.total) / 1e9)
    }

    private func timeLeft(_ download: ModelStore.Download) -> String? {
        guard let seconds = download.secondsLeft else {
            return nil
        }
        // Under a minute and a half it counts down in tens of seconds, so the end never reads as stuck.
        guard seconds >= 90 else {
            let tens = max(10, Int((seconds / 10).rounded(.up)) * 10)
            return tr("About \(tens) s left", "약 \(tens)초 남음")
        }
        let minutes = Int((seconds / 60).rounded())
        return tr("About \(minutes) min left", "약 \(minutes)분 남음")
    }

    private func line(@ViewBuilder _ leading: () -> some View, @ViewBuilder trailing: () -> some View) -> some View {
        HStack {
            leading()
            Spacer()
            trailing()
        }
        .frame(height: 40)
        .overlay(alignment: .bottom) { Hairline() }
    }
}
