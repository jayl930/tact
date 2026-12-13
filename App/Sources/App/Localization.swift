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

    @MainActor static func clips(_ count: Int) -> String {
        tr(count == 1 ? "1 clip" : "\(count) clips", "샘플 \(count)개")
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
            return korean + show(String(message.dropFirst(english.count)))
        }
        return message
    }

    static func show(_ error: any Error) -> String {
        show(error.localizedDescription)
    }

    private static let korean = [
        "The transcription engine stopped unexpectedly.": "변환이 갑자기 중단됐어요.",
        "Cancelled.": "취소했어요.",
        "Tact can't read audio from this file.": "이 파일에서 오디오를 읽을 수 없어요.",
        "Tact quit while recording.": "녹음하는 중에 Tact가 종료됐어요.",
        "Unexpected engine result.": "변환 결과를 읽을 수 없어요.",
        "The transcription model is not installed. Download it in Settings.": "변환 모델이 없어요. 설정에서 다운로드해 주세요.",
        "Could not load the transcription model.": "변환 모델을 불러오지 못했어요.",
        "No speech in the chosen parts.": "선택한 부분에 말소리가 없어요.",
        "Couldn't learn a voice from these parts.": "선택한 부분으로는 목소리를 학습할 수 없어요.",
        "This audio format isn't supported.": "지원하지 않는 오디오 형식이에요.",
        "No microphone is available.": "사용할 수 있는 마이크가 없어요.",
        "Tact needs microphone access. Allow it in System Settings › Privacy & Security › Microphone.":
            "마이크 권한이 필요해요. 시스템 설정 › 개인정보 보호 및 보안 › 마이크에서 Tact를 허용해 주세요.",
        "Online and hybrid meetings need Screen & System Audio Recording. Allow Tact in System Settings › Privacy & Security.":
            "온라인·하이브리드 회의를 녹음하려면 화면 및 시스템 오디오 녹음 권한이 필요해요. 시스템 설정 › 개인정보 보호 및 보안에서 Tact를 허용해 주세요.",
        "Could not reach the transcription engine.": "변환을 시작하지 못했어요.",
        "No display found for system audio capture.": "시스템 오디오를 녹음할 디스플레이를 찾지 못했어요.",
        "Recording stopped: no more sound was coming in. Everything up to then is saved.":
            "소리가 더 들어오지 않아 녹음을 멈췄어요. 그때까지 녹음한 내용은 저장했어요.",
        "Add a folder first.": "저장할 폴더를 먼저 추가해 주세요.",
    ]

    private static let prefixes = [
        ("Recording stopped: the audio couldn't be saved. ", "오디오를 저장할 수 없어 녹음을 멈췄어요. "),
        ("Unsupported audio format: ", "지원하지 않는 오디오 형식이에요: "),
        ("Transcription failed", "변환하지 못했어요"),
        ("Couldn't save the file: ", "파일을 저장하지 못했어요: "),
        ("Couldn't transcribe again: ", "다시 변환하지 못했어요: "),
        ("Tact can't find the folder: ", "폴더를 찾을 수 없어요: "),
    ]
}

extension String {
    /// For a menu item: a macOS menu grows as wide as its longest item, past the window.
    var menuItem: String {
        count > 40 ? String(prefix(39)) + "…" : self
    }
}
