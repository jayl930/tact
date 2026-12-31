import Testing
@testable import TactAudio

@Suite struct RoomSoundTests {
    /// A room that was as loud as `peaks`, a minute each.
    private func heard(_ peaks: [Float]) -> RoomSound {
        var room = RoomSound()
        for peak in peaks {
            add(peak, to: &room)
        }
        return room
    }

    private func add(_ peak: Float, seconds: Int = 60, to room: inout RoomSound) {
        for _ in 0..<seconds {
            room.add(peak)
        }
    }

    private func minutes(_ count: Int, _ peak: Float) -> [Float] {
        [Float](repeating: peak, count: count)
    }

    @Test func tenQuietMinutesInARowAreQuiet() {
        var room = heard([0.5] + minutes(9, 0.01))
        add(0.01, seconds: 59, to: &room)
        #expect(!room.isQuiet)
        room.add(0.01)
        #expect(room.isQuiet)
    }

    @Test func aMinuteThatIsNotQuietEndsIt() {
        var room = heard([0.5] + minutes(12, 0.01))
        #expect(room.isQuiet)
        add(0.3, to: &room)
        #expect(!room.isQuiet)
        for _ in 0..<9 {
            add(0.01, to: &room)
        }
        #expect(!room.isQuiet)
        add(0.01, to: &room)
        #expect(room.isQuiet)
    }

    @Test func quietIsLessThanAnEighthOfTheLoudestMinute() {
        #expect(!heard([0.5] + minutes(20, 0.0625)).isQuiet)
        #expect(heard([0.5] + minutes(10, 0.0624)).isQuiet)
        #expect(heard([0.1, 0.5] + minutes(10, 0.05)).isQuiet)
    }

    @Test func aCoughDoesNotMakeAMinuteLoud() {
        var room = heard([0.5] + minutes(9, 0.01))
        room.add(1)
        add(0.01, seconds: 59, to: &room)
        #expect(room.isQuiet)
    }

    /// Nothing was ever loud, so nothing has gone quiet.
    @Test func aRoomThatWasNeverLoudIsNotQuiet() {
        #expect(!heard(minutes(30, 0)).isQuiet)
        #expect(!heard(minutes(30, 0.01)).isQuiet)
    }
}
