import Foundation
import Testing
import TactEngineKit
@testable import TactCore

@Suite struct LiveNamesTests {
    private let minsu = Person(name: "김민수", colorIndex: 0)
    private let user = Person(name: "나", colorIndex: 7, isMe: true)
    private let session = UUID()

    /// Live text as the transcript keeps it, with the library beside it.
    private struct Talk {
        var lines: LiveLines
        var people: [Person]

        func person(_ id: Person.ID) -> Person? { people.first { $0.id == id } }
        mutating func change(_ change: (inout LiveLines) -> Void) {
            let people = people
            lines.change({ id in people.first { $0.id == id } }, change)
        }
        mutating func add(_ line: LiveLine) { change { $0.add(line) } }
        mutating func tell(_ speaker: LiveSpeaker, _ line: LiveLine) { change { $0.tell(speaker, line: line.id) } }
        mutating func name(_ speaker: LiveSpeaker, _ person: Person?) { change { $0.name(speaker, as: person?.id) } }
        /// Of every line there, in order.
        var labels: [LiveLabel?] { lines.lines.map(lines.names(person).label) }
    }

    private func talk(_ mode: MeetingMode) -> Talk {
        Talk(lines: LiveLines(mode: mode), people: [minsu, user])
    }

    private func voice(_ track: TrackKind, _ index: Int, in session: UUID? = nil) -> LiveSpeaker {
        LiveSpeaker(session: session ?? self.session, track: track, index: index)
    }

    /// Far enough apart that none is taken for another's echo.
    private func line(_ start: Double, _ speaker: LiveSpeaker, _ text: String = "네") -> LiveLine {
        LiveLine(track: speaker.track, start: start, end: start + 2, text: text, speaker: speaker)
    }

    private func line(_ start: Double, _ track: TrackKind, _ text: String = "네") -> LiveLine {
        LiveLine(track: track, start: start, end: start + 2, text: text)
    }

    // MARK: Numbers and names

    @Test func numbersGoByTheFirstLineAcrossBothTracks() {
        var talk = talk(.inPerson)
        talk.add(line(0, voice(.mic, 0)))
        talk.add(line(20, voice(.mic, 1)))
        talk.add(line(40, voice(.system, 0)))
        talk.add(line(60, voice(.mic, 0)))
        talk.add(line(80, voice(.system, 1)))
        #expect(talk.labels == [.number(1), .number(2), .number(3), .number(1), .number(4)])
    }

    @Test func aNameLeavesTheOtherNumbersAlone() {
        var talk = talk(.inPerson)
        talk.add(line(0, voice(.mic, 0)))
        talk.add(line(20, voice(.mic, 1)))
        talk.name(voice(.mic, 0), minsu)
        #expect(talk.labels == [.named("김민수"), .number(2)])
        // Nobody else is called by the number that was theirs.
        talk.add(line(40, voice(.mic, 2)))
        #expect(talk.labels == [.named("김민수"), .number(2), .number(3)])
        talk.name(voice(.mic, 0), user)
        #expect(talk.labels.first == .me)
        talk.name(voice(.mic, 0), nil)
        #expect(talk.labels == [.number(1), .number(2), .number(3)])
    }

    @Test func aVoiceWithANameTakesNoNumber() {
        var talk = talk(.inPerson)
        // Known before its first line.
        talk.name(voice(.mic, 0), minsu)
        talk.name(voice(.mic, 5), nil)
        talk.add(line(0, voice(.mic, 0)))
        talk.add(line(20, voice(.mic, 1)))
        #expect(talk.labels == [.named("김민수"), .number(1)])
        // Taken back, it needs one after all.
        talk.name(voice(.mic, 0), nil)
        #expect(talk.labels == [.number(2), .number(1)])
    }

    @Test func onePersonOnBothTracksHasOneLabel() {
        var talk = talk(.hybrid)
        talk.name(voice(.mic, 0), minsu)
        talk.name(voice(.system, 0), minsu)
        talk.add(line(0, voice(.mic, 0)))
        talk.add(line(20, voice(.system, 0)))
        #expect(talk.labels == [.named("김민수"), .named("김민수")])
        let rows = LiveLook.rows(talk.lines.lines, from: 0, names: talk.lines.names(talk.person), knowsSides: true)
        #expect(rows.map(\.showsLabel) == [true, false])
        #expect(rows.map(\.gap) == [0, 3])
    }

    @Test func theLibraryCanChangeMeanwhile() {
        var talk = talk(.hybrid)
        talk.name(voice(.mic, 0), minsu)
        talk.add(line(0, voice(.mic, 0)))
        talk.add(line(20, voice(.system, 0)))
        #expect(talk.labels == [.named("김민수"), .number(1)])
        talk.people[0].name = "민수"
        #expect(talk.labels == [.named("민수"), .number(1)])
        // Deleted, they are a number, and not me: it was someone else's voice.
        talk.people.removeFirst()
        #expect(talk.labels == [.number(2), .number(1)])
        // It stays theirs when someone new speaks.
        talk.add(line(40, voice(.system, 1)))
        #expect(talk.labels == [.number(2), .number(1), .number(3)])
    }

    // MARK: Echoes

    private static let remoteText = "다음 주 화요일까지 보고서를 보내 드리겠습니다"

    @Test func anEchoTakesNoNumber() {
        var talk = talk(.auto)
        let echo = line(0.2, voice(.mic, 0), Self.remoteText)
        talk.add(echo)
        #expect(talk.labels == [.number(1)])
        talk.add(line(0, voice(.system, 0), Self.remoteText))
        #expect(talk.labels == [.number(1)])
        #expect(talk.lines.lines.map(\.track) == [.system])
        // Nor does it count as a voice in the room.
        talk.add(line(20, voice(.mic, 1)))
        #expect(talk.labels == [.number(1), .me])
        // What is told of a line that is gone changes nothing.
        talk.tell(voice(.mic, 2), echo)
        #expect(talk.labels == [.number(1), .me])
    }

    @Test func anEchoLeavesMeAlone() {
        var talk = talk(.hybrid)
        talk.add(line(0, voice(.mic, 0)))
        // Heard through the speakers, and there before the line it is the echo of.
        talk.add(line(20.2, voice(.mic, 1), Self.remoteText))
        #expect(talk.labels == [.me, .number(1)])
        talk.add(line(20, voice(.system, 0), Self.remoteText))
        #expect(talk.labels == [.me, .number(1)])
        #expect(talk.lines.lines.map(\.track) == [.mic, .system])
    }

    /// A voice counts from the first of the lines it still has.
    @Test func aVoiceWhoseFirstLineWasAnEchoComesLater() {
        var talk = talk(.inPerson)
        talk.name(voice(.mic, 0), minsu)
        talk.name(voice(.mic, 1), user)
        talk.add(line(0.2, voice(.mic, 0), Self.remoteText))
        talk.add(line(20, voice(.mic, 1)))
        talk.add(line(40, voice(.mic, 0)))
        talk.add(line(0, voice(.system, 0), Self.remoteText))
        #expect(talk.labels == [.number(1), .me, .named("김민수")])
        talk.people = []
        #expect(talk.labels == [.number(1), .number(2), .number(3)])
    }

    // MARK: The microphone

    @Test func onlineTheMicIsMe() {
        var talk = talk(.online)
        talk.add(line(0, .mic))
        talk.add(line(20, voice(.system, 0)))
        talk.add(line(40, .system))
        #expect(talk.labels == [.me, .number(1), nil])
    }

    @Test func inHybridTheOnlyVoiceOfTheMicIsMe() {
        var talk = talk(.hybrid)
        talk.add(line(0, voice(.mic, 0)))
        #expect(talk.labels == [.me])
        talk.add(line(20, voice(.system, 0)))
        #expect(talk.labels == [.me, .number(1)])
        // A second one, which can still turn out to be an echo.
        talk.add(line(40, voice(.mic, 1)))
        #expect(talk.labels == [.me, .number(1), .number(2)])
        // It wasn't: now I can be either.
        talk.add(line(60, voice(.system, 0)))
        #expect(talk.labels == [.number(3), .number(1), .number(2), .number(1)])
        talk.name(voice(.mic, 0), user)
        #expect(talk.labels == [.me, .number(1), .number(2), .number(1)])
    }

    @Test func inHybridAKnownVoiceOfTheMicIsWhoItIs() {
        var talk = talk(.hybrid)
        talk.add(line(0, voice(.mic, 0)))
        talk.name(voice(.mic, 0), minsu)
        #expect(talk.labels == [.named("김민수")])
    }

    @Test func inAutomaticTheMicIsMeOnceTheMacPlaysSomeone() {
        var talk = talk(.auto)
        talk.add(line(0, voice(.mic, 0)))
        #expect(talk.labels == [.number(1)])
        talk.add(line(20, voice(.system, 0)))
        #expect(talk.labels == [.me, .number(2)])
    }

    @Test func inPersonTheMicIsNeverTakenForMe() {
        var talk = talk(.inPerson)
        talk.add(line(0, voice(.mic, 0)))
        #expect(talk.labels == [.number(1)])
        talk.name(voice(.mic, 0), user)
        #expect(talk.labels == [.me])
    }

    // MARK: Late speakers and sessions

    @Test func aSpeakerCanComeAfterTheLine() {
        var talk = talk(.inPerson)
        let first = line(0, .mic)
        talk.add(first)
        talk.add(line(20, voice(.mic, 1)))
        #expect(talk.labels == [nil, .number(1)])
        talk.tell(voice(.mic, 0), first)
        #expect(talk.labels == [.number(2), .number(1)])
        // Of a line nobody knows.
        talk.tell(voice(.mic, 3), line(50, .mic))
        #expect(talk.labels == [.number(2), .number(1)])
    }

    @Test func aLateSpeakerStaysWhenTheLineIsPutInAgain() {
        var talk = talk(.hybrid)
        var mixed = line(10, .mic, "보고서를 보내 드리겠습니다 저희는 내일 확인할게요")
        mixed.end = 16
        mixed.wordStarts = [10, 11, 11.5, 13, 14, 15]
        talk.add(mixed)
        talk.tell(voice(.mic, 0), mixed)
        #expect(talk.labels == [.me])
        // The other side's line shortens it, from the line as it came.
        talk.add(LiveLine(track: .system, start: 9.8, end: 12.5, text: "보고서를 보내 드리겠습니다", wordStarts: [9.8, 10.9, 11.4],
                          speaker: voice(.system, 0)))
        #expect(talk.lines.lines.last?.text == "저희는 내일 확인할게요")
        #expect(talk.labels == [.number(1), .me])
    }

    @Test func sessionsAreKeptApart() {
        var talk = talk(.hybrid)
        let next = UUID()
        talk.add(line(0, voice(.system, 0)))
        talk.name(voice(.system, 0), minsu)
        talk.add(line(20, voice(.mic, 0)))
        // After a rest the voices are counted from the start again.
        talk.add(line(40, voice(.system, 0, in: next)))
        talk.add(line(60, voice(.mic, 0, in: next)))
        // One voice of the mic in each is still the only one.
        #expect(talk.labels == [.named("김민수"), .me, .number(2), .me])
        talk.add(line(80, voice(.mic, 1, in: next)))
        talk.add(line(100, voice(.mic, 1, in: next)))
        #expect(talk.labels == [.named("김민수"), .number(4), .number(2), .number(5), .number(3), .number(3)])
    }

    @Test func labelsAreInTheLanguageOfTheApp() {
        #expect([LiveLabel.me, .named("김민수"), .number(2)].map { $0.text(.korean) } == ["나", "김민수", "참여자 2"])
        #expect([LiveLabel.me, .number(2)].map { $0.text(.english) } == ["Me", "Speaker 2"])
    }
}
