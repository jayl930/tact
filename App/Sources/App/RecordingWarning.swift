/// What is wrong with the recording under way, shown under the timer.
enum RecordingWarning {
    case micLost, micSilent, systemAudioLost, systemAudioSilent
    /// Automatic without the system audio permission, started where nobody saw the card that says so.
    case micOnly
    case lowSpace

    @MainActor var text: String {
        switch self {
        case .micLost:
            tr("No microphone. Tact is recording system audio only.", "마이크가 끊겨 시스템 오디오만 녹음하고 있어요.")
        case .micSilent:
            tr("No sound from the mic. Check that it isn't muted and the lid is open.", "마이크 소리가 들어오지 않아요. 음소거 여부나 MacBook 덮개를 확인해 주세요.")
        case .systemAudioLost:
            tr("No system audio. Tact is recording your mic only.", "시스템 오디오가 들어오지 않아 마이크만 녹음하고 있어요.")
        case .systemAudioSilent:
            tr("No sound from system audio. Check that it isn't muted.", "시스템 오디오에서 소리가 들리지 않아요. 음소거 여부를 확인해 주세요.")
        case .micOnly:
            tr("Without the system audio permission, Tact is recording your mic only.", "시스템 오디오 권한이 없어 마이크만 녹음하고 있어요.")
        case .lowSpace:
            tr("Your disk is almost full. The recording may stop early.", "저장 공간이 부족해요. 녹음이 중간에 멈출 수 있어요.")
        }
    }
}
