import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// Bottom of the sidebar while something is transcribing.
struct ProcessingCard: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Library.self) private var library

    var body: some View {
        if let current = queue.current, let recording = library.row(current.recordingID) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(tr("Processing", "처리 중"))
                    Spacer()
                    Text("\(Int(current.progress.fraction * 100))%").monospacedDigit()
                        .numberRoll(Int(current.progress.fraction * 100))
                }
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                Text(recording.title).textRole(.secondary).lineLimit(1)
                ProgressView(value: current.progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(Palette.on)
                    // The next recording follows without a gap: its bar is there at once, and doesn't run back from the end.
                    .id(current.recordingID)
                Text(stageText(current.progress.stage))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(10)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.hairline))
        }
    }

    private func stageText(_ stage: EngineProgress.Stage) -> String {
        let waiting = max(0, queue.waitingCount)
        return waiting > 0 ? "\(stage.title) · " + tr("\(waiting) waiting", "\(waiting)개 대기") : stage.title
    }
}

extension EngineProgress.Stage {
    @MainActor var title: String {
        switch self {
        case .loading: tr("Starting", "시작 중")
        case .transcribing: tr("Transcribing", "변환 중")
        case .findingSpeakers: tr("Separating speakers", "목소리 구분 중")
        case .downloading: tr("Downloading models", "모델 다운로드 중")
        }
    }
}
