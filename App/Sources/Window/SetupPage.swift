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
                .padding(EdgeInsets(top: 40, leading: 28, bottom: 28, trailing: 28))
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
            Text(tr("Tact transcribes on this Mac. Download two models once. After that it works offline, and your meetings never leave the Mac.",
                    "Tact는 Mac 안에서 음성을 텍스트로 변환해요. 처음 한 번만 모델을 내려받으면 인터넷 없이도 쓸 수 있고, 회의 내용은 외부로 전송되지 않아요."))
                .textRole(.body)
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 22)
            Hairline()
            // Picked from the Mac's language at first launch; this is the first place to change it.
            line(tr("Language", "언어"),
                 note: tr("For Tact’s menus. Each meeting has its own.", "Tact 화면에 쓰는 언어예요. 회의 언어는 회의마다 골라요.")) {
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
            line(tr("Speaker model", "참석자 구분 모델"),
                 note: tr("Tells voices apart. Comes with every choice above.", "누가 말했는지 목소리로 나눠요. 어떤 모델을 골라도 같이 받아요.")) {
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
            tr("The fastest. An hour takes about 80 seconds on a MacBook Air M4.", "가장 빨라요. MacBook Air M4에서 1시간 회의를 80초 정도에 변환해요.")
        case ModelCatalog.gpu.id:
            tr("Just as accurate, a little slower, and the Mac gets warmer.", "정확도는 같지만 조금 더 오래 걸리고 Mac이 더 따뜻해져요.")
        default:
            tr("A smaller, less accurate model for when disk space is short.", "저장 공간이 부족할 때 쓰는 작은 모델이에요. 정확도는 떨어져요.")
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
                    note: tr("The model is downloaded. Only this last step runs again.", "모델은 다 받았어요. 마지막 준비만 다시 하면 돼요.")) {
                ActionButton(tr("Retry", "다시 시도")) { neuralEngine.prepare() }
            }
        } else if neuralEngine.isPreparing || (models.isInstalled(chosen.id) && models.speakerModelsInstalled) {
            VStack(alignment: .leading, spacing: 8) {
                progress(tr("Preparing for this Mac", "이 Mac에 맞게 준비 중"), tr("A few minutes", "몇 분 정도"),
                         fraction: neuralEngine.progress ?? 0)
                Text(settings.introSeen
                    ? tr("Only this once.", "처음 한 번만 해요.")
                    : tr("Only this once. You can keep reading.", "처음 한 번만 해요. 계속 읽고 있어도 돼요."))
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
                Text(tr("Takes a few minutes. Meanwhile, turn on recording and see how Tact works.",
                        "몇 분 걸려요. 그동안 녹음 권한을 켜고 사용법을 볼 수 있어요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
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
                ? tr("This model needs \(chosen.size). Free up some space.", "이 모델은 \(chosen.size)가 필요해요. 공간을 비워 주세요.")
                : tr("This model needs \(chosen.size). Free up space, or pick \(small.shortName) (\(small.size)).",
                     "이 모델은 \(chosen.size)가 필요해요. 공간을 비우거나 \(small.shortName)(\(small.size))를 골라 주세요.")
        } else {
            let stopped = tr("Download stopped", "다운로드가 중단됐어요")
            // Nothing to count when only the small speaker model is missing, or before the first 0.1 GB.
            title = models.stopped[chosen.id].flatMap { $0.received >= 50_000_000 ? "\(stopped) · \(amount($0))" : nil } ?? stopped
            note = tr("Check the internet connection. It goes on from where it was.", "인터넷 연결을 확인해 주세요. 받은 곳부터 이어서 받아요.")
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
