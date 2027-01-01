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

    /// Who comes to a meeting: the people listed, or `nobody` in their place, and how many others.
    @MainActor static func people(_ count: Int, others: Int?, nobody: String) -> String {
        let listed = count == 0 ? nobody : people(count)
        return switch others {
        case nil: count == 0 ? listed : listed + " + α"
        case 0?: listed
        case let others?: listed + " + " + tr("\(others)", "\(others)명")
        }
    }

    /// One choice of how many others come.
    @MainActor static func others(_ count: Int?) -> String {
        switch count {
        case nil: tr("Auto", "자동")
        case 0?: tr("None", "없음")
        case let count?: tr("\(count)", "\(count)명")
        }
    }

    /// A recording with all that belongs to it is a note in the app; the text alone is its transcript.
    @MainActor static func transcripts(_ count: Int) -> String {
        tr(count == 1 ? "1 note" : "\(count) notes", "기록 \(count)개")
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
    static func show(_ saved: String) -> String {
        let message = renamed.reduce(saved) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
            .replacingOccurrences(of: fullDisk, with: "Not enough free space.", options: .regularExpression)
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

    /// SQLite's own words for it, which end with the command that failed.
    private static let fullDisk = "(?s)(SQLite error \\d+: )?database or disk is full.*"

    /// What messages said in an earlier version, where they may have been saved, and what they say now.
    /// Also found inside a longer message, after "Couldn't transcribe again: ".
    private static let renamed = [
        "No speech in the chosen parts.": "No speech in the selected segments.",
        "Couldn't learn a voice from these parts.": "Couldn't learn a voice from the selected segments.",
        "Recording stopped: no more sound was coming in. Everything up to then is saved.":
            "Recording stopped because no audio was detected. Everything up to that point was saved.",
        "This library was used by a newer Tact. Download the latest version.":
            "This library was created by a newer version of Tact. Please update Tact.",
        "The download was damaged.": "The downloaded file was damaged.",
        "The download could not be unpacked.": "Couldn't unpack the downloaded file.",
        "The engine returned no result.": "The transcription engine returned no result.",
        "The engine could not read the job: ": "The transcription engine couldn't read the job: ",
        "No transcriber for this job.": "No transcriber available for this job.",
        "Nothing prepares the encoder here.": "Encoder setup isn't available on this Mac.",
        "Could not load the transcription model.":
            "Couldn't load the transcription model. In Settings, use another model, then delete this one and download it again.",
    ]

    private static let korean = [
        "The transcription engine stopped unexpectedly.": "변환이 갑자기 중단됐어요.",
        "Cancelled.": "취소했어요.",
        "Tact can't read audio from this file.": "이 파일에서 오디오를 읽을 수 없어요.",
        "Tact quit while recording.": "녹음하는 중에 Tact가 종료됐어요.",
        "Unexpected engine result.": "변환 결과를 읽을 수 없어요.",
        "The transcription model is not installed. Download it in Settings.": "변환 모델이 없어요. 설정에서 다운로드해 주세요.",
        "Couldn't load the transcription model. In Settings, use another model, then delete this one and download it again.":
            "변환 모델을 불러오지 못했어요. 설정에서 다른 모델을 사용한 다음, 이 모델을 삭제하고 다시 다운로드해 주세요.",
        "Couldn't tell the voices apart.": "목소리를 구분하지 못했어요.",
        "No speech in the selected segments.": "선택한 구간에 말소리가 없어요.",
        "Couldn't learn a voice from the selected segments.": "이 구간으로는 학습하기 어려워요",
        "This audio format isn't supported.": "지원하지 않는 오디오 형식이에요.",
        "No microphone is available.": "사용할 수 있는 마이크가 없어요.",
        "Tact needs microphone access. Allow it in System Settings › Privacy & Security › Microphone.":
            "마이크 권한이 필요해요. 시스템 설정 › 개인정보 보호 및 보안 › 마이크에서 Tact를 허용해 주세요.",
        "Online and hybrid meetings need Screen & System Audio Recording. Allow Tact in System Settings › Privacy & Security.":
            "온라인·하이브리드 회의를 녹음하려면 화면 및 시스템 오디오 녹음 권한이 필요해요. 시스템 설정 › 개인정보 보호 및 보안에서 Tact를 허용해 주세요.",
        "Could not reach the transcription engine.": "변환을 시작하지 못했어요.",
        "No display found for system audio capture.": "시스템 오디오를 녹음할 디스플레이를 찾지 못했어요.",
        "Recording stopped because no audio was detected. Everything up to that point was saved.":
            "소리가 더 이상 들어오지 않아 녹음을 멈췄어요. 그때까지 녹음된 내용은 저장했어요.",
        "This library was created by a newer version of Tact. Please update Tact.":
            "더 최신 버전의 Tact에서 만든 데이터예요. 최신 버전으로 업데이트해 주세요.",
        "The downloaded file was damaged.": "다운로드한 파일이 손상됐어요.",
        "Couldn't unpack the downloaded file.": "다운로드한 파일의 압축을 풀지 못했어요.",
        "The server refused the download.": "서버에서 다운로드를 거부했어요.",
        "The transcription engine returned no result.": "변환 엔진에서 결과를 반환하지 않았어요.",
        "The Neural Engine models are missing.": "Neural Engine 모델 파일을 찾을 수 없어요.",
        "No transcriber available for this job.": "이 작업을 처리할 변환기가 없어요.",
        "Encoder setup isn't available on this Mac.": "이 Mac에서는 인코더를 준비할 수 없어요.",
        "Not enough free space.": "저장 공간이 부족해요.",
        "The file is still downloading from iCloud.": "iCloud에서 파일을 다운로드하고 있어요.",
    ]

    private static let prefixes = [
        ("Recording stopped: the audio couldn't be saved. ", "오디오를 저장할 수 없어 녹음을 멈췄어요. "),
        ("The transcription engine couldn't read the job: ", "변환 엔진이 작업을 읽지 못했어요: "),
        ("Unsupported audio format: ", "지원하지 않는 오디오 형식이에요: "),
        ("Transcription failed", "변환하지 못했어요"),
        ("Couldn't save the file: ", "파일을 저장하지 못했어요: "),
        ("Couldn't transcribe again: ", "다시 변환하지 못했어요: "),
        ("Tact can't find the folder: ", "폴더를 찾을 수 없어요: "),
    ]
}
