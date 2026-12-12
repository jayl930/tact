import Foundation
import Observation
import TactCore

/// Holds the app language where every view can read it; `AppSettings.appLanguage` sets it.
/// Views that call `tr` redraw when it changes.
@MainActor
@Observable
final class Localization {
    static let shared = Localization()
    var language = AppLanguage.english
}

extension AppLanguage {
    @MainActor static var current: AppLanguage { Localization.shared.language }

    @MainActor static func people(_ count: Int) -> String {
        tr(count == 1 ? "1 person" : "\(count) people", "\(count)명")
    }

    @MainActor static func transcripts(_ count: Int) -> String {
        tr(count == 1 ? "1 transcript" : "\(count) transcripts", "회의록 \(count)개")
    }
}

/// The text in the app's language: `tr("Folders", "폴더")`.
@MainActor
func tr(_ english: String, _ korean: String) -> String {
    AppLanguage.current.pick(english, korean)
}

/// Errors reach the app in English: from the engine helper, the recorder and the library, where they
/// may have been saved before the language changed. Shows Tact's own in the app's language, and
/// anything else (the system's) as it is.
@MainActor
enum ErrorText {
    static func show(_ message: String) -> String {
        guard AppLanguage.current == .korean else {
            return message
        }
        if let known = korean[message] {
            return known
        }
        for (english, korean) in prefixes where message.hasPrefix(english) {
            return korean + message.dropFirst(english.count)
        }
        return message
    }

    static func show(_ error: any Error) -> String {
        show(error.localizedDescription)
    }

    private static let korean = [
        "The transcription engine stopped unexpectedly.": "변환 엔진이 갑자기 멈췄습니다.",
        "Cancelled.": "취소했습니다.",
        "Tact can't read audio from this file.": "이 파일의 오디오를 읽을 수 없습니다.",
        "Tact quit while recording.": "녹음 중에 Tact가 종료됐습니다.",
        "Unexpected engine result.": "변환 엔진의 응답을 읽을 수 없습니다.",
        "The transcription model is not installed. Download it in Settings.": "변환 모델이 없습니다. 설정에서 받아 주세요.",
        "Could not load the transcription model.": "변환 모델을 불러오지 못했습니다.",
        "No speech in the chosen parts.": "고른 구간에 말소리가 없습니다.",
        "Couldn't learn a voice from these parts.": "이 구간으로는 목소리를 학습할 수 없습니다.",
        "This audio format isn't supported.": "지원하지 않는 오디오 형식입니다.",
        "No microphone is available.": "사용할 수 있는 마이크가 없습니다.",
        "Tact needs microphone access. Allow it in System Settings › Privacy & Security › Microphone.":
            "마이크 접근 권한이 필요합니다. 시스템 설정 › 개인정보 보호 및 보안 › 마이크에서 허용해 주세요.",
        "Online and hybrid meetings need Screen & System Audio Recording. Allow Tact in System Settings › Privacy & Security.":
            "온라인·하이브리드 회의를 녹음하려면 화면 및 시스템 오디오 녹음 권한이 필요합니다. 시스템 설정 › 개인정보 보호 및 보안에서 Tact를 허용해 주세요.",
        "Could not reach the transcription engine.": "변환 엔진에 연결하지 못했습니다.",
        "No display found for system audio capture.": "시스템 오디오를 녹음할 디스플레이를 찾지 못했습니다.",
        "The microphone stopped sending audio.": "마이크 입력이 끊겼습니다.",
    ]

    private static let prefixes = [
        ("Unsupported audio format: ", "지원하지 않는 오디오 형식입니다: "),
        ("Transcription failed", "변환하지 못했습니다"),
        ("Couldn't save the file: ", "파일을 저장하지 못했습니다: "),
        ("System audio stopped: ", "시스템 오디오가 멈췄습니다: "),
    ]
}
