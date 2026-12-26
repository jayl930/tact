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

    var body: some View {
        if showsIntro {
            SetupIntro(ready: models.isReady(modelID: chosen.id), skip: skip, finish: finish) { introStatus }
                .padding(IntroMetrics.margins)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .onAppear { settings.introStarted = true }
        } else {
            ScrollView { setup }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private var setup: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 0) {
            Text(tr("Set up Tact", "시작하기"))
                .textRole(.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            Text(tr("Tact transcribes locally on your Mac. Download the models once to work offline—your audio never leaves your device.",
                    "Tact는 모든 음성 변환을 이 Mac 안에서 처리해요. 모델을 한 번만 다운로드하면 인터넷 없이도 쓸 수 있고, 회의 내용이 외부로 나가지 않아요."))
                .textRole(.body)
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 22)
            Hairline()
            // Picked from the Mac's language at first launch; this is the first place to change it.
            line(tr("Language", "언어"),
                 note: tr("Language for Tact's interface. Each meeting can use its own transcription language.",
                          "앱 화면에 표시할 언어예요. 녹음 언어는 회의마다 따로 설정할 수 있어요.")) {
                Segmented(selection: $settings.appLanguage, options: AppLanguage.allCases, fills: true) { $0.title }
                    .frame(width: 160)
            }
            Hairline()
            Text(tr("Transcription model", "변환 모델"))
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 14)
                .padding(.bottom, 12)
            tiles
            Text(about(chosen))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .padding(.bottom, Space.standard)
            Hairline()
            line(tr("Speaker model", "목소리 구분 모델"),
                 note: tr("Separates speakers by voice. Included with all options above.", "목소리를 분석해 참여자를 구분해요. 어떤 변환 모델을 선택해도 함께 다운로드돼요.")) {
                speakerState.textRole(.secondary).foregroundStyle(Palette.secondary)
            }
            Hairline()
            action.padding(.top, 18)
        }
        // One centered column, as wide as the board's, at any window width.
        .frame(maxWidth: IntroMetrics.width, alignment: .leading)
        .padding(EdgeInsets(top: 40, leading: 28, bottom: 28, trailing: 28))
        .frame(maxWidth: .infinity)
    }

    private func line(_ title: String, note: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: Space.large) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(note)
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.vertical, 14)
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
            message(tr("Tact is ready", "이제 Tact를 쓸 수 있어요"),
                    note: tr("You can start now, or finish reading.", "바로 시작해도 되고, 끝까지 읽어도 돼요.")) {
                ActionButton(tr("Get started", "시작하기"), kind: .primary, action: finish)
            }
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

    /// The recommended one is wider: it is the one to pick.
    private var tiles: some View {
        GeometryReader { space in
            let gap: CGFloat = 10
            let unit = (space.size.width - gap * CGFloat(ModelCatalog.all.count - 1)) / (CGFloat(ModelCatalog.all.count - 1) + Self.wide)
            HStack(spacing: gap) {
                ForEach(ModelCatalog.all) { model in
                    tile(model).frame(width: max(0, unit * (model.isRecommended ? Self.wide : 1)))
                }
            }
        }
        .frame(height: 84)
    }

    private static let wide: CGFloat = 1.75

    private func about(_ model: ModelInfo) -> String {
        switch model.id {
        case ModelCatalog.neuralEngine.id:
            tr("Fastest option. Transcribes 1 hour in ~80 seconds on an M4 MacBook Air.", "가장 빨라요. M4 MacBook Air 기준 1시간 분량을 약 80초 만에 변환해요.")
        case ModelCatalog.gpu.id:
            tr("Same accuracy, slightly slower, and runs warmer.", "정확도는 같지만 변환 시간이 조금 더 길고 발열이 늘어날 수 있어요.")
        default:
            tr("Compact model for limited disk space, with lower accuracy.", "저장 공간이 부족할 때 적합한 경량 모델이에요. 정확도는 다소 낮아요.")
        }
    }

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
            .padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
            message(tr("Couldn’t prepare it", "준비하지 못했어요"),
                    note: tr("Model is already downloaded. Only the final setup step will run again.", "모델 다운로드는 끝났어요. 마지막 최적화 단계만 다시 진행해요.")) {
                ActionButton(tr("Retry", "다시 시도")) { neuralEngine.prepare() }
            }
        } else if neuralEngine.isPreparing || (models.isInstalled(chosen.id) && models.speakerModelsInstalled) {
            VStack(alignment: .leading, spacing: 8) {
                progress(tr("Optimizing for this Mac", "이 Mac에 맞게 최적화 중"), tr("A few minutes", "몇 분 정도"),
                         fraction: neuralEngine.progress ?? 0)
                Text(settings.introSeen
                    ? tr("Only runs once.", "최초 1회만 진행돼요.")
                    : tr("Only runs once. Feel free to keep reading.", "최초 1회만 진행돼요. 기다리는 동안 가이드를 계속 읽으셔도 돼요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
            }
        } else if let download = models.downloading[chosen.id] {
            // All there; checking and unpacking it takes some seconds more.
            if download.total > 0, download.received >= download.total {
                progress(tr("Finishing the download", "다운로드 마무리 중"), nil, fraction: 1)
            } else {
                progress(tr("Downloading · \(amount(download))", "다운로드 중 · \(amount(download))"), timeLeft(download),
                         fraction: download.fraction)
            }
        } else if models.speakerProgress != nil {
            progress(tr("Downloading", "다운로드 중"), nil, fraction: 0)
        } else if stopped {
            stoppedMessage
        } else {
            downloadButton
        }
    }

    private var downloadButton: some View {
        VStack(spacing: 10) {
            Button(action: start) {
                Text(tr("Download · \(chosen.size)", "다운로드 · \(chosen.size)"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(Palette.faint, in: Capsule())
                    .overlay { Capsule().strokeBorder(Palette.outline, lineWidth: 1.5) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            if !settings.introSeen {
                Text(tr("Takes a few minutes. While it downloads, you can grant recording permissions and preview how Tact works.",
                        "몇 분 정도 걸려요. 다운로드하는 동안 녹음 권한을 설정하고 사용법을 살펴볼 수 있어요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var stoppedMessage: some View {
        let title: String
        let note: String
        if models.outOfSpace {
            title = tr("Not enough free space", "저장 공간이 부족해요")
            let small = ModelCatalog.smallest
            note = chosen.id == small.id
                ? tr("This model requires \(chosen.size) of free space. Free up some space to continue.",
                     "\(chosen.size)의 여유 공간이 필요해요. 저장 공간을 확보해 주세요.")
                : tr("This model requires \(chosen.size) of free space. Free up space or choose \(small.shortName) (\(small.size)).",
                     "\(chosen.size)의 여유 공간이 필요해요. 공간을 확보하거나 \(small.shortName)(\(small.size))를 선택해 주세요.")
        } else {
            let stopped = tr("Download stopped", "다운로드가 중단됐어요")
            // Nothing to count when only the small speaker model is missing, or before the first 0.1 GB.
            title = models.stopped[chosen.id].flatMap { $0.received >= 50_000_000 ? "\(stopped) · \(amount($0))" : nil } ?? stopped
            note = tr("Check your internet connection. The download will resume where it left off.", "인터넷 연결을 확인해 주세요. 중단된 지점부터 이어서 다운로드해요.")
        }
        return message(title, note: note) {
            ActionButton(tr("Retry", "다시 시도"), action: start)
        }
    }

    private func start() {
        models.dropUnfinished(except: chosen.id)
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

    /// What happened, what to do about it, and the button for it.
    private func message(_ title: String, note: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: Space.large) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).textRole(.section).monospacedDigit()
                Text(note)
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            button()
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .contain)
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
}
