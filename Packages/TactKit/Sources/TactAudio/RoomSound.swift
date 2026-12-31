/// Tells when the room has gone quiet: much quieter than the meeting was, for a while. Counted by the minute,
/// so a cough or a chair doesn't make it loud, and a pause for thought doesn't make it quiet.
struct RoomSound {
    /// Peaks in a minute: it is given one a second.
    private static let minute = 60
    /// A minute under this share of the loudest one is quiet (-18 dB).
    private static let quietShare: Float = 1 / 8
    private static let minutesUntilQuiet = 10

    /// The minute that isn't over yet.
    private var sum: Float = 0
    private var count = 0
    /// The average of the loudest minute so far.
    private var loudest: Float = 0
    /// Quiet minutes in a row, up to now.
    private var quietMinutes = 0

    var isQuiet: Bool { quietMinutes >= Self.minutesUntilQuiet }

    /// The loudest sample of the last moment, 0...1. Once a second, not while paused.
    mutating func add(_ peak: Float) {
        sum += peak
        count += 1
        guard count == Self.minute else {
            return
        }
        let average = sum / Float(count)
        sum = 0
        count = 0
        loudest = max(loudest, average)
        quietMinutes = average < loudest * Self.quietShare ? quietMinutes + 1 : 0
    }
}
