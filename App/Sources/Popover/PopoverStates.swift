import DesignSystem
import SwiftUI
import TactCore

/// The popover before the models are installed: what is missing, and the way to the setup page.
/// While they download it shows how far along they are.
struct SetupCard: View {
    @Environment(ModelStore.self) private var models
    @Environment(AppSettings.self) private var settings
    @Environment(\.appActions) private var actions

    var body: some View {
        VStack(spacing: 8) {
            Image("AppMark")
                .resizable()
                .frame(width: 28, height: 28)
                // The name is beside it; the mark itself says nothing more.
                .accessibilityHidden(true)
            Text(fraction == nil ? tr("Finish setting up Tact", "초기 설정을 마쳐 주세요") : tr("Setting up Tact", "Tact 설정 중"))
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 4)
            Text(note)
                .font(.system(size: 12))
                .lineSpacing(2)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 230)
            if let fraction {
                ProgressBar(fraction: fraction).frame(width: 200).padding(.top, 6)
            }
            ActionButton(fraction == nil ? tr("Open setup", "설정 열기") : tr("Show progress", "진행 상황 보기")) { actions.openWindow() }
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    /// How far the models still to come are, or nil when nothing is downloading.
    private var fraction: Double? {
        models.downloading[settings.modelID]?.fraction ?? models.speakerProgress
    }

    private var note: String {
        guard let fraction else {
            return tr("Download the speech models before you start recording.", "녹음하려면 먼저 음성 모델을 다운로드해야 해요.")
        }
        let percent = Int(fraction * 100)
        return tr("Downloading speech model · \(percent)%. Ready to record once complete.",
                  "음성 모델 다운로드 중 · \(percent)%. 완료되면 녹음할 수 있어요.")
    }
}

/// Under Record after Stop: which recording it was, and how its transcript is coming along. A click opens
/// it in the window. No "Saved": a recording that wasn't saved would say so instead.
struct SavedRow: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(PopoverModel.self) private var model
    @Environment(\.appActions) private var actions
    let recording: Recording
    @State private var hovering = false

    private static let inset: CGFloat = 10
    private static let spacing: CGFloat = 8
    private static let chevronWidth: CGFloat = 7

    var body: some View {
        Button { actions.openTranscript(recording.id) } label: { label }
            .buttonStyle(.pressableRow)
            .accessibilityLabel([title, statusText].compactMap(\.self).joined(separator: ", "))
            // Over the row, not in its label: a button inside another's label gets no clicks of its own.
            .overlay(alignment: .trailing) {
                if waitsForClick {
                    Button { queue.transcribeNow(recording.id) } label: { pill }
                        .buttonStyle(.pressable)
                        .padding(.trailing, Self.inset + Self.chevronWidth + Self.spacing)
                }
            }
            .tracksHover($hovering)
            // A click closes the popover under a still pointer, which reports no exit.
            .onChange(of: model.isOpen) { _, open in
                if !open {
                    hovering = false
                }
            }
            .animation(Motion.swap, value: recording.status)
    }

    private var label: some View {
        HStack(spacing: Self.spacing) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            // The status stays whole on one line; the title gives way, in its middle.
            status
                .lineLimit(1)
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .hoverTint(hovering, rest: Palette.secondary, over: Palette.text)
                .frame(width: Self.chevronWidth)
        }
        .font(.system(size: 12))
        .padding(.horizontal, Self.inset)
        .frame(height: 32)
        .background(hovering ? Palette.control : Palette.tile, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }

    private var title: String {
        recording.title + " · " + AppLanguage.current.length(recording.duration)
    }

    /// Manual: it is transcribed when the user says so, with a button in the status's place.
    private var waitsForClick: Bool {
        recording.status == .waiting && recording.waitReason != .onReturn
    }

    private var pill: some View {
        Text(tr("Transcribe", "변환"))
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .frame(height: 22)
            .overlay(Capsule(style: .circular).strokeBorder(Palette.outline, lineWidth: 1))
            .contentShape(Capsule())
    }

    private var percent: Int {
        let progress = queue.current.flatMap { $0.recordingID == recording.id ? $0.progress : nil }
        return Int((progress?.fraction ?? 0) * 100)
    }

    /// Nil where a button stands instead, which says it itself.
    private var statusText: String? {
        switch recording.status {
        case .processing: tr("Transcribing \(percent)%", "변환 중 \(percent)%")
        case .queued: tr("Waiting to transcribe", "변환 대기 중")
        case .waiting: waitsForClick ? nil : tr("Transcribes on return", "복귀 후 변환")
        case .done: tr("Transcribed", "변환 완료")
        case .failed: tr("Couldn’t transcribe", "변환하지 못했어요")
        case .recording: nil
        }
    }

    @ViewBuilder
    private var status: some View {
        if waitsForClick {
            // Keeps the button's place free.
            pill.hidden()
        } else if let statusText {
            if recording.status == .processing {
                Text(statusText)
                    .monospacedDigit()
                    .numberRoll(percent)
                    .foregroundStyle(Palette.secondary)
            } else {
                Text(statusText)
                    .foregroundStyle(recording.status == .failed ? Palette.failed : Palette.secondary)
                    // One status fades into the next, instead of its words changing in place.
                    .id(recording.status)
            }
        }
    }
}

/// Under Record the first time: macOS hasn't been asked about the mic yet. Its question opens in a
/// window of its own, which closes the popover, so this says what is coming before it does.
struct MicrophoneAsk: View {
    @Environment(PopoverModel.self) private var model

    var body: some View {
        AccessRow(icon: "mic", text: tr("Tact needs the mic to record.", "녹음하려면 마이크 권한이 필요해요."),
                  button: tr("Allow…", "허용…")) { model.allowMicrophone() }
    }
}

/// Under Record while an online or hybrid meeting is up and Tact may not hear the Mac yet: said before
/// the call, not when Record fails.
struct SystemAudioAsk: View {
    @Environment(RecordingAccess.self) private var access

    var body: some View {
        if access.systemAudio == .needsReopening {
            AccessRow(icon: "waveform", text: tr("Already enabled? Reopen Tact to apply.", "권한을 허용했다면 Tact를 다시 실행해 주세요."),
                      button: tr("Reopen", "다시 열기")) { access.reopenTact() }
        } else {
            AccessRow(icon: "waveform", text: tr("Allow system audio to record other participants.", "상대방 소리를 녹음하려면 시스템 오디오 권한이 필요해요."),
                      button: tr("Allow…", "허용…")) { access.allowSystemAudio() }
        }
    }
}

private struct AccessRow: View {
    let icon: String
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
            Text(text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            ActionButton(button, size: Metrics.smallControl, action: action)
        }
        .font(.system(size: 12))
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(minHeight: 32)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
    }
}
