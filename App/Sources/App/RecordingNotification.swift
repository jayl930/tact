/// What macOS's notifications say about a recording that goes on, but not as it should.
enum RecordingNotification {
    case micLost, micSilent, micOff
    case defaultMicrophone
    case systemAudioLost, systemAudioSilent

    @MainActor func post() {
        let (title, body) = text
        Notifier.post(title: title, body: body)
    }

    @MainActor private var text: (title: String, body: String) {
        switch self {
        case .micLost:
            (tr("The microphone stopped", "마이크가 끊겼어요"),
             tr("Tact is still recording system audio.", "시스템 오디오는 계속 녹음하고 있어요."))
        case .micSilent:
            (tr("Microphone is silent", "마이크 소리가 들리지 않아요"),
             tr("Tact is recording but hears nothing. Check that it isn't muted.",
                "녹음 중이지만 소리가 들어오지 않아요. 음소거되어 있는지 확인해 주세요."))
        case .micOff:
            (tr("Microphone is silent", "마이크 소리가 들리지 않아요"),
             tr("Tact is recording but hears nothing. Check that the mic isn't muted and the MacBook's lid is open.",
                "녹음 중이지만 소리가 들어오지 않아요. 마이크 음소거 여부나 MacBook 덮개가 열려 있는지 확인해 주세요."))
        case .defaultMicrophone:
            (tr("Your microphone isn't connected", "선택한 마이크가 연결되어 있지 않아요"),
             tr("Tact is recording with the Mac's default microphone.", "Mac 기본 마이크로 녹음하고 있어요."))
        case .systemAudioLost:
            (tr("System audio stopped", "시스템 오디오가 끊겼어요"),
             tr("Tact is still recording your microphone.", "마이크는 계속 녹음하고 있어요."))
        case .systemAudioSilent:
            (tr("System audio is silent", "시스템 오디오 소리가 들리지 않아요"),
             tr("Tact is recording but hears nothing. Check that it isn't muted.",
                "녹음 중이지만 소리가 들어오지 않아요. 음소거되어 있는지 확인해 주세요."))
        }
    }
}
