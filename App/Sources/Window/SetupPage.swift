import DesignSystem
import SwiftUI
import TactCore

/// First launch: installs the speaker models and the transcription model that suits this Mac, next to a
/// dimmed sidebar. It asks about the model only when the disk is too full or this Mac can't run it.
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
            centered
        }
    }

    /// In the middle of the pane; scrolls when the window is lower than the page.
    private var centered: some View {
        GeometryReader { pane in
            ScrollView {
                setup.frame(maxWidth: .infinity, minHeight: pane.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private static let width: CGFloat = 524

    private var setup: some View {
        @Bindable var settings = settings
        return VStack(spacing: 0) {
            mac.padding(.bottom, 28)
            Text(tr("Set up Tact", "시작하기"))
                .textRole(.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            Text(tr("Tact transcribes locally on your Mac. Download the models once to work offline—your audio never leaves your device.",
                    "Tact는 모든 음성 변환을 이 Mac 안에서 처리해요. 모델을 한 번만 다운로드하면 인터넷 없이도 쓸 수 있고, 회의 내용이 외부로 나가지 않아요."))
                .textRole(.body)
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                // Narrower than the lines below, so its two lines are about as long as each other.
                .frame(maxWidth: 440)
                .padding(.bottom, 22)
            Hairline()
            // Picked from the Mac's language at first launch; this is the first place to change it.
            line(tr("Language", "언어"),
                 note: tr("Language for Tact's interface.\nEach meeting can use its own transcription language.",
                          "앱 화면에 표시할 언어예요.\n녹음 언어는 회의마다 따로 설정할 수 있어요.")) {
                Segmented(selection: $settings.appLanguage, options: AppLanguage.allCases, fills: true) { $0.title }
                    .frame(width: 160)
            }
            Hairline()
            line(tr("Transcription model", "변환 모델"),
                 note: tr("Automatically installs the best model for this Mac.\nYou can change it later in Settings.",
                          "이 Mac에 맞는 모델을 자동으로 설치해요. 설정에서 언제든 변경할 수 있어요.")) {
                modelState.textRole(.secondary).foregroundStyle(Palette.secondary)
            }
            Hairline()
            line(tr("Speaker model", "목소리 구분 모델"),
                 note: tr("Separates speakers by voice.", "목소리를 분석해 참여자를 구분해요.")) {
                speakerState.textRole(.secondary).foregroundStyle(Palette.secondary)
            }
            Hairline()
            action.padding(.top, 18)
        }
        .frame(maxWidth: Self.width)
        .padding(28)
    }

    /// The Mac Tact picked the model for.
    private var mac: some View {
        let mac = ThisMac.current
        return VStack(spacing: 0) {
            MacPicture(isLaptop: mac.isLaptop)
            Text(mac.name)
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 14)
            Text(tr("\(mac.chip) · \(mac.memory) GB memory", "\(mac.chip) · 메모리 \(mac.memory) GB"))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.top, 3)
        }
        .accessibilityElement(children: .combine)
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
    /// itself is back: it asks what to do.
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

    // MARK: Models

    @ViewBuilder
    private var modelState: some View {
        if neuralEngine.needsOtherVersion {
            // What is installed is of no use here; the page offers this one instead.
            Text(ModelCatalog.gpu.size)
        } else if models.isInstalled(chosen.id) {
            installed
        } else {
            Text(chosen.size)
        }
    }

    private var installed: some View {
        HStack(spacing: 6) {
            Text(tr("Installed", "설치됨"))
            Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.text)
        }
    }

    @ViewBuilder
    private var speakerState: some View {
        if models.speakerModelsInstalled {
            installed
        } else if let progress = models.speakerProgress {
            Text("\(Int(progress * 100))%").monospacedDigit().numberRoll(Int(progress * 100))
        } else {
            Text("21 MB")
        }
    }

    // MARK: Download

    /// A download or the preparing runs, or all is done.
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
            failedMessage
        } else if neuralEngine.isPreparing || (models.isInstalled(chosen.id) && models.speakerModelsInstalled) {
            VStack(alignment: .leading, spacing: 8) {
                progress(tr("Optimizing for this Mac", "이 Mac에 맞게 최적화 중"), tr("Takes a few minutes", "몇 분 소요"),
                         fraction: neuralEngine.progress ?? 0)
                Text(settings.introSeen
                    ? tr("Only runs once.", "처음 한 번만 진행돼요.")
                    : tr("Only runs once. Feel free to keep reading.", "처음 한 번만 진행돼요. 기다리는 동안 가이드를 계속 읽어도 돼요."))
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
        } else if models.speakerProgress != nil, models.stopped[chosen.id] == nil {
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

    @ViewBuilder
    private var stoppedMessage: some View {
        if let shortage = models.shortage {
            spaceMessage(shortage)
        } else {
            let stopped = tr("Download stopped", "다운로드가 중단됐어요")
            // Nothing to count when only the small speaker model is missing, or before the first 0.1 GB.
            let title = models.stopped[chosen.id].flatMap { $0.received >= 50_000_000 ? "\(stopped) · \(amount($0))" : nil } ?? stopped
            message(title, note: tr("Check your internet connection. The download will resume where it left off.",
                                    "인터넷 연결을 확인해 주세요. 중단된 지점부터 이어서 다운로드해요.")) {
                ActionButton(tr("Retry", "다시 시도"), action: start)
            }
        }
    }

    /// Offers the small model where that one fits. With the chosen model installed only the speaker model is
    /// missing, and another transcription model wouldn't help.
    private func spaceMessage(_ shortage: ModelShortage) -> some View {
        let small = ModelCatalog.smallest
        let installed = models.isInstalled(chosen.id)
        let offersSmall = !installed && chosen.id != small.id && models.fits(small)
        let needed = shortage.neededText
        let free = shortage.freeText
        let least = installed ? needed : small.size
        let note = offersSmall
            ? tr(
                "\(needed) of free space is required, with \(free) available. The compact model needs only \(small.size), though it’s less accurate.",
                "여유 공간이 \(needed) 필요하지만 현재 \(free)만 남아 있어요. 경량 모델(\(small.size))로 시작할 수 있지만 정확도는 다소 낮아요.")
            : tr("\(least) of free space is required. Free up some space to continue.",
                 "여유 공간이 \(least) 필요해요. 저장 공간을 확보해 주세요.")
        return message(tr("Not enough free space", "저장 공간이 부족해요"), note: note) {
            HStack(spacing: Space.tight) {
                if offersSmall {
                    ActionButton(tr("Use compact model", "경량 모델로 시작"), kind: .quiet) { install(small) }
                }
                ActionButton(tr("Check again", "다시 확인"), action: checkAgain)
            }
        }
    }

    /// There may be room for the best model now. One that is installed already stays.
    private func checkAgain() {
        let isSmall = chosen.id == ModelCatalog.smallest.id && !models.isInstalled(chosen.id)
        install(isSmall ? ModelCatalog.recommended : chosen)
    }

    /// The model is there, but macOS couldn't prepare it. When it fails again, the GPU version is left.
    @ViewBuilder
    private var failedMessage: some View {
        if neuralEngine.needsOtherVersion {
            let gpu = ModelCatalog.gpu
            message(tr("This Mac needs a different model", "다른 버전의 모델이 필요해요"),
                    note: tr("Same accuracy. This requires an additional \(gpu.size) download.",
                             "정확도는 그대로예요. 호환되는 모델(\(gpu.size))을 추가로 다운로드해요.")) {
                ActionButton(tr("Download", "다운로드")) {
                    // Of no use on this Mac, and the other one needs its room.
                    models.delete(chosen.id)
                    install(gpu)
                }
            }
        } else {
            message(tr("Couldn’t finish optimizing", "최적화에 실패했어요"),
                    note: tr("The model is already downloaded. Only the final optimization step will run again.",
                             "모델 다운로드는 끝났어요. 마지막 최적화 단계만 다시 진행해요.")) {
                ActionButton(tr("Retry", "다시 시도")) { neuralEngine.retry() }
            }
        }
    }

    private func install(_ model: ModelInfo) {
        if model.id != chosen.id {
            settings.modelID = model.id
        }
        start()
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

/// The Mac being set up: a laptop, or a screen on its stand, with Tact on it.
private struct MacPicture: View {
    let isLaptop: Bool

    private let screen = UnevenRoundedRectangle(
        topLeadingRadius: 10, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 10
    )

    var body: some View {
        VStack(spacing: 0) {
            Image("AppMark")
                .resizable()
                .frame(width: 34, height: 34)
                .frame(width: 148, height: 94)
                .background(Palette.tile, in: screen)
                .overlay { screen.strokeBorder(Palette.outline, lineWidth: 1.5) }
            if isLaptop {
                UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
                    .fill(Palette.outline)
                    .frame(width: 184, height: 6)
            } else {
                Rectangle().fill(Palette.outline).frame(width: 28, height: 12)
                Capsule().fill(Palette.outline).frame(width: 64, height: 4)
            }
        }
        .accessibilityHidden(true)
    }
}
