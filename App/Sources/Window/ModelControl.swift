import DesignSystem
import SwiftUI

/// At the end of a transcription model's row in Settings: how its download or the preparing is coming along,
/// or the button for what comes next.
struct ModelControl: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelStore.self) private var models
    @Environment(NeuralEngineStore.self) private var neuralEngine
    let model: ModelInfo
    /// The model whose delete is being asked about.
    @Binding var deleting: String?

    var body: some View {
        let used = settings.modelID == model.id
        // Before the rest: one that was just picked is prepared while another one is still in use.
        if let progress = neuralEngine.progress(of: model.id) {
            bar(tr("Preparing · \(Int(progress * 100))%", "준비 중 · \(Int(progress * 100))%"), fraction: progress)
        } else if neuralEngine.failed(model.id) {
            HStack(spacing: 10) {
                Text(tr("Couldn’t finish optimizing", "최적화에 실패했어요")).textRole(.secondary).foregroundStyle(Palette.failed)
                HStack(spacing: Space.tight) {
                    ActionButton(tr("Retry", "다시 시도")) {
                        if used {
                            neuralEngine.retry()
                        } else {
                            use()
                        }
                    }
                    deleteMenu
                }
            }
        } else if let download = models.downloading[model.id], !used || !models.isInstalled(model.id) {
            HStack(spacing: 10) {
                bar(amount(download), fraction: download.fraction)
                // The one in use is needed.
                if !used {
                    CancelButton {
                        SecondClick.ignore()
                        models.cancel(model.id)
                    }
                    .disabled(download.isComplete)
                    .opacity(download.isComplete ? 0.5 : 1)
                }
            }
        } else if used {
            Text(tr("In use", "사용 중"))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .frame(height: Metrics.control)
        } else if models.isInstalled(model.id) {
            HStack(spacing: Space.tight) {
                ActionButton(tr("Use", "사용"), action: use)
                deleteMenu
            }
        } else if models.stopped[model.id] != nil {
            HStack(spacing: 10) {
                Text(models.outOfSpace ? tr("Not enough free space", "저장 공간이 부족해요") : tr("Download stopped", "다운로드가 중단됐어요"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                ActionButton(tr("Retry", "다시 시도")) { models.download(model) }
            }
        } else {
            ActionButton(tr("Download", "다운로드")) { models.download(model) }
        }
    }

    /// Not for the one in use, nor for the GPU version while its file stands in for the Neural Engine version's.
    @ViewBuilder private var deleteMenu: some View {
        if !models.isNeeded(model.id, using: settings.modelID) {
            MoreMenu {
                MenuRow(tr("Delete", "삭제"), danger: true) { deleting = model.id }
            }
        }
    }

    private func use() {
        // Left open, the question could delete the model in use.
        deleting = nil
        neuralEngine.use(model.id)
    }

    /// "0.8 / 2.3 GB"
    private func amount(_ download: ModelStore.Download) -> String {
        String(format: "%.1f / %.1f GB", Double(download.received) / 1e9, Double(download.total) / 1e9)
    }

    private func bar(_ text: String, fraction: Double) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(text).textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary)
            ProgressBar(fraction: fraction).frame(width: 120)
        }
        .frame(minHeight: Metrics.control)
    }
}
