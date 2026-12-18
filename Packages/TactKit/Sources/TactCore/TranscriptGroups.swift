import Foundation

/// How the transcript list is cut up, newest first: the last days by name, then whole months, as Notes
/// does. Narrowed to some days, the list goes day by day instead.
public struct TranscriptGroup: Identifiable, Sendable, Hashable {
    public enum Kind: Hashable, Sendable {
        case today
        case yesterday
        /// The 7 days before yesterday, and the 30 before today.
        case lastWeek
        case lastMonth
        /// The first day of the month.
        case month(Date)
        /// The start of the day.
        case day(Date)
    }

    public var kind: Kind
    public var recordings: [Recording]

    public var id: Kind { kind }

    /// Whether its rows say their date: they don't under a heading that is one day.
    public var rowsShowDate: Bool {
        switch kind {
        case .today, .yesterday, .day: false
        case .lastWeek, .lastMonth, .month: true
        }
    }

    public func title(_ language: AppLanguage, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch kind {
        case .today: language.pick("Today", "오늘")
        case .yesterday: language.pick("Yesterday", "어제")
        case .lastWeek: language.pick("Previous 7 Days", "지난 7일")
        case .lastMonth: language.pick("Previous 30 Days", "지난 30일")
        case .month(let start): language.month(start, calendar: calendar)
        case .day(let start): language.day(start, now: now, calendar: calendar)
        }
    }

    /// A month says how many it holds: it is far back, and may be long.
    public var showsCount: Bool {
        if case .month = kind {
            return true
        }
        return false
    }

    /// `recordings` newest first. `byDay` for a list narrowed to some days.
    public static func groups(_ recordings: [Recording], byDay: Bool, now: Date = Date(),
                              calendar: Calendar = .current) -> [TranscriptGroup] {
        let today = calendar.startOfDay(for: now)
        var groups: [TranscriptGroup] = []
        for recording in recordings.sorted(by: { $0.startedAt > $1.startedAt }) {
            let kind = byDay ? .day(calendar.startOfDay(for: recording.startedAt))
                : kind(of: recording.startedAt, today: today, calendar: calendar)
            if groups.last?.kind == kind {
                groups[groups.count - 1].recordings.append(recording)
            } else {
                groups.append(TranscriptGroup(kind: kind, recordings: [recording]))
            }
        }
        return groups
    }

    private static func kind(of date: Date, today: Date, calendar: Calendar) -> Kind {
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
        switch ago {
        case ...0: return .today
        case 1: return .yesterday
        case 2...7: return .lastWeek
        case 8...30: return .lastMonth
        default: return .month(calendar.dateInterval(of: .month, for: date)?.start ?? date)
        }
    }
}
