import Foundation

/// Which saved meeting is probably starting: the one last recorded on the same weekday at about this time.
public enum MeetingGuess {
    /// A meeting that hasn't been recorded for longer than this has probably stopped or moved.
    private static let weeks = 5.0
    private static let minutes = 30

    /// `recordings` in any order. Nil when none fits, which is a new meeting.
    public static func meetingID(at now: Date, in recordings: [Recording], calendar: Calendar = .current) -> UUID? {
        let oldest = now.addingTimeInterval(-weeks * 7 * 86_400 - Double(minutes) * 60)
        let weekday = calendar.component(.weekday, from: now)
        let minute = minuteOfDay(now, calendar)
        return recordings
            .filter { $0.meetingID != nil && $0.startedAt >= oldest && $0.startedAt < now }
            .filter {
                calendar.component(.weekday, from: $0.startedAt) == weekday
                    && abs(minuteOfDay($0.startedAt, calendar) - minute) <= minutes
            }
            .max { $0.startedAt < $1.startedAt }?
            .meetingID
    }

    private static func minuteOfDay(_ date: Date, _ calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}
