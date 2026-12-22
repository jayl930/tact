import Foundation

/// How the transcript list is cut up, newest first: each of the last 7 days by name, then the rest of
/// this month, then whole months. Narrowed to some days, the list goes day by day instead.
public struct TranscriptGroup: Identifiable, Sendable, Hashable {
    public enum Kind: Hashable, Sendable {
        case today
        case yesterday
        /// The start of the day: one of the 5 days before yesterday, or any day of a list narrowed to days.
        case day(Date)
        /// This month before the last 7 days.
        case thisMonth
        /// The first day of an earlier month.
        case month(Date)
    }

    public var kind: Kind
    public var recordings: [Recording]

    public var id: Kind { kind }

    /// Whether its rows say their date: they don't under a heading that is one day.
    public var rowsShowDate: Bool {
        switch kind {
        case .today, .yesterday, .day: false
        case .thisMonth, .month: true
        }
    }

    /// "오늘", "12월 15일 화요일", "이번 달", "11월"; a month of another year says the year.
    public func title(_ language: AppLanguage, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch kind {
        case .today: language.pick("Today", "오늘")
        case .yesterday: language.pick("Yesterday", "어제")
        case .day(let start): language.dayHeading(start, now: now, calendar: calendar)
        case .thisMonth: language.pick("This Month", "이번 달")
        case .month(let start): language.monthHeading(start, now: now, calendar: calendar)
        }
    }

    /// An earlier month says how many it holds: it is far back, and may be long.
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
        // Asking the calendar about each of thousands is slow, so only the first of a group is asked about.
        var start = Date.distantFuture
        for recording in recordings.sorted(by: { $0.startedAt > $1.startedAt }) {
            if recording.startedAt >= start {
                groups[groups.count - 1].recordings.append(recording)
                continue
            }
            let kind = byDay ? .day(calendar.startOfDay(for: recording.startedAt))
                : kind(of: recording.startedAt, today: today, calendar: calendar)
            // Where clocks change at midnight, the day before can count as today.
            if groups.last?.kind == kind {
                groups[groups.count - 1].recordings.append(recording)
            } else {
                groups.append(TranscriptGroup(kind: kind, recordings: [recording]))
            }
            start = switch kind {
            case .today: today
            case .yesterday, .day: calendar.startOfDay(for: recording.startedAt)
            case .thisMonth, .month: calendar.dateInterval(of: .month, for: recording.startedAt)?.start ?? recording.startedAt
            }
        }
        return groups
    }

    private static func kind(of date: Date, today: Date, calendar: Calendar) -> Kind {
        let day = calendar.startOfDay(for: date)
        let ago = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch ago {
        case ...0: return .today
        case 1: return .yesterday
        case 2...6: return .day(day)
        default:
            if calendar.isDate(date, equalTo: today, toGranularity: .month) {
                return .thisMonth
            }
            return .month(calendar.dateInterval(of: .month, for: date)?.start ?? date)
        }
    }
}
