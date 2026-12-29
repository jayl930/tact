import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// What "Learn voice" says for a named speaker, and whether it does anything. The speaker's menu and the row
/// over the transcript show the same.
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
        tr("Learns this speaker's voice from clear audio segments.", "이 참여자의 선명한 음성 구간으로 목소리를 학습해요.")
    }

    init(_ group: SpeakerGroup, as person: Person.ID, in recording: Recording, result: MeetingResult,
         library: Library, teacher: VoiceTeacher, tries: LearnTries) {
        let speaker = teacher.clearest(of: group, in: result)
        let outcome = tries.outcome(of: speaker, as: person)
        let learning = teacher.isLearning(recording.id, speaker: speaker)
        let learned = library.learnedVoice(of: person, from: recording.id)
        let unclear = !learned && (outcome == .unclear || !teacher.canLearn(from: recording, speaker: speaker))
        self.speaker = speaker
        self.person = person
        self.learned = learned
        muted = learned || learning || unclear
        symbol = learned ? "checkmark" : "waveform"
        title = learned ? tr("Voice learned", "학습 완료")
            : learning ? tr("Learning…", "학습 중…")
            : unclear ? tr("Not enough clear audio", "선명한 음성이 부족해요")
            : outcome == .failed ? tr("Learning failed · Try again", "학습 실패 · 다시 시도")
            : tr("Learn voice", "목소리 학습")
    }

    func learn(from recording: Recording, teacher: VoiceTeacher, tries: LearnTries) {
        tries.learn(from: recording, speaker: speaker, as: person, teacher: teacher)
    }
}

/// How learning a voice went where it was asked for, by speaker and person, so another one starts anew.
@MainActor
@Observable
final class LearnTries {
    enum Outcome {
        case unclear
        /// The engine stopped, so it is worth another try.
        case failed
    }

    private struct Key: Hashable {
        let speaker: Int
        let person: Person.ID
    }

    private var outcomes: [Key: Outcome] = [:]

    func outcome(of speaker: Int, as person: Person.ID) -> Outcome? {
        outcomes[Key(speaker: speaker, person: person)]
    }

    func learn(from recording: Recording, speaker: Int, as person: Person.ID, teacher: VoiceTeacher) {
        let key = Key(speaker: speaker, person: person)
        Task {
            do {
                let unclear = try await teacher.learnAll(from: recording, speaker: speaker, person: person) == .unclear
                outcomes[key] = unclear ? .unclear : nil
            } catch is CancellationError {
                // Already learning from this speaker, or it is someone else by now.
            } catch {
                outcomes[key] = error as? EngineError == .crashed ? .failed : .unclear
            }
        }
    }
}
