import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// What "Learn voice" says in the menu of a named speaker, and whether it does anything.
@MainActor
struct SpeakerLearning {
    let title: String
    let symbol: String
    /// It is learned, being learned, or there is too little to learn from: a click does nothing.
    let muted: Bool
    let learned: Bool
    /// The voice that is learned from: the clearest one of the speaker.
    private let speaker: Int
    private let person: Person.ID

    static var help: String {
        tr("Learns this speaker's voice from clear audio segments.", "잘 들리는 구간만 골라 목소리를 익혀요")
    }

    init(_ group: SpeakerGroup, as person: Person.ID, in recording: Recording, result: MeetingResult,
         library: Library, teacher: VoiceTeacher, tries: LearnTries) {
        let lesson = teacher.lesson(of: group, in: recording, result: result)
        speaker = lesson.speaker
        self.person = person
        learned = lesson.state == .learned
        muted = !lesson.state.isLeft
        symbol = learned ? "checkmark" : "waveform"
        title = switch lesson.state {
        case .learned: tr("Voice learned", "학습 완료")
        case .learning: tr("Learning…", "학습 중…")
        case .unclear: tr("Not enough clear audio", "깨끗한 음성이 부족해요")
        case .failed: tr("Learning failed · Try again", "학습 실패 · 다시 시도")
        case .ready, .unnamed: tr("Learn voice", "목소리 학습")
        }
    }

    func learn(from recording: Recording, teacher: VoiceTeacher, tries: LearnTries) {
        Task { await teacher.learn(from: recording, speaker: speaker, as: person) }
    }
}

/// How a try went is kept by the `VoiceTeacher` now, for every place that shows it. This only stands in the
/// calls of the speaker's menu.
@MainActor
final class LearnTries {}
