import Foundation
import Synchronization

/// The language Tact's own text is in: the windows, the popover and the transcript files.
/// Every string is written in both languages where it is used.
public enum AppLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case korean = "ko"

    /// Its own name, the same in either language.
    public var title: String {
        switch self {
        case .english: "English"
        case .korean: "한국어"
        }
    }

    /// First launch: Korean on a Mac set to Korean, English on any other.
    public static func initial(preferredLanguages: [String]) -> AppLanguage {
        preferredLanguages.first?.lowercased().hasPrefix("ko") == true ? .korean : .english
    }

    public func pick(_ english: String, _ korean: String) -> String {
        self == .korean ? korean : english
    }

    /// The Korean object marker after a word: "을" after a syllable that ends in a consonant ("제목을"),
    /// "를" after one that doesn't ("날짜를"). Signs after the last Korean letter are skipped.
    public static func objectMarker(after text: String) -> String {
        guard let last = text.unicodeScalars.last(where: { (0xAC00...0xD7A3).contains($0.value) }) else {
            return "을"
        }
        return (last.value - 0xAC00) % 28 == 0 ? "를" : "을"
    }

    /// The Korean "to" after a name or a server's address: "으로" after a consonant ("Anthropic으로",
    /// "example.com으로"), "로" after a vowel or ㄹ ("OpenAI로"). A Latin word goes by how it is read.
    public static func directionMarker(after text: String) -> String {
        guard let last = text.unicodeScalars.last else {
            return "로"
        }
        if (0xAC00...0xD7A3).contains(last.value) {
            let final = (last.value - 0xAC00) % 28
            return final == 0 || final == 8 ? "로" : "으로"
        }
        return text.lowercased().wholeMatch(of: /.*(m|n|[aeiou][ckpt]|app|[036])/) == nil ? "로" : "으로"
    }

    // MARK: Dates and lengths

    /// "10:02"
    public func time(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, "HH:mm", calendar)
    }

    /// "Today", "Yesterday", "Mon, 8 Dec"; with the year once it is another one.
    public func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return pick("Today", "오늘")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return pick("Yesterday", "어제")
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return format(date, pick("EEE, d MMM", "M월 d일 (E)"), calendar)
        }
        return format(date, pick("EEE, d MMM yyyy", "yyyy년 M월 d일 (E)"), calendar)
    }

    /// A list's heading for one day: "12월 15일 화요일", "Tuesday, 15 Dec"; with the year once it is another one.
    public func dayHeading(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return format(date, pick("EEEE, d MMM", "M월 d일 EEEE"), calendar)
        }
        return format(date, pick("EEEE, d MMM yyyy", "yyyy년 M월 d일 EEEE"), calendar)
    }

    /// A list's heading for a month: "11월", "November"; with the year once it is another one.
    public func monthHeading(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return format(date, pick("MMMM", "M월"), calendar)
        }
        return month(date, calendar: calendar)
    }

    /// A time with its half of the day, so it reads as a time: "오전 10:00", "10:00 AM".
    public func clock(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, pick("h:mm a", "a h:mm"), calendar)
    }

    /// The day of the month and its weekday, under a heading that names the month: "11일 금요일", "Fri 11".
    public func dayOfMonth(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, pick("EEE d", "d일 EEEE"), calendar)
    }

    /// "8 Dec"; with the year once it is another one.
    public func date(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return format(date, sameYear ? pick("d MMM", "M월 d일") : pick("d MMM yyyy", "yyyy년 M월 d일"), calendar)
    }

    /// The title of a recording made without a meeting: "12월 11일 오전 회의", "11 Dec morning meeting".
    /// Morning until 12, afternoon until 18, evening after. Start~end beside it tells two mornings apart.
    public func untitledMeeting(_ start: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: start)
        let part = hour < 12 ? pick("morning", "오전") : hour < 18 ? pick("afternoon", "오후") : pick("evening", "저녁")
        return pick("\(format(start, "d MMM", calendar)) \(part) meeting", "\(format(start, "M월 d일", calendar)) \(part) 회의")
    }

    /// True for a title in the shape `untitledMeeting` gives, in either language: nobody named this
    /// meeting yet. By shape, not by its start: the Mac's time zone may have changed since.
    public static func isUntitledMeeting(_ title: String) -> Bool {
        [#"^\d{1,2}월 \d{1,2}일 (오전|오후|저녁) 회의$"#, #"^\d{1,2} \p{L}+ (morning|afternoon|evening) meeting$"#].contains { shape in
            title.range(of: shape, options: .regularExpression) != nil
        }
    }

    /// "November 2026", "2026년 11월"
    public func month(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, pick("MMMM yyyy", "yyyy년 M월"), calendar)
    }

    /// "8 Dec – 14 Dec", "11월 3일 – 14일"; one day alone; "November 2026" for a whole month.
    public func days(_ range: DayRange, now: Date = Date(), calendar: Calendar = .current) -> String {
        if range.isMonth(calendar: calendar) {
            return month(range.first, calendar: calendar)
        }
        let first = date(range.first, now: now, calendar: calendar)
        if range.first == range.last {
            return first
        }
        let sameMonth = calendar.isDate(range.first, equalTo: range.last, toGranularity: .month)
        let last = self == .korean && sameMonth ? format(range.last, "d일", calendar) : date(range.last, now: now, calendar: calendar)
        return "\(first) – \(last)"
    }

    /// "Today 10:02"
    public func dayAndTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        "\(day(date, now: now, calendar: calendar)) \(time(date, calendar: calendar))"
    }

    /// A meeting's length: "18 min", "1 h 2 min"; seconds below a minute.
    public func length(_ seconds: Double) -> String {
        if seconds < 59.5 {
            return secondsLength(seconds)
        }
        let minutes = Int((seconds / 60).rounded())
        let (hours, rest) = (minutes / 60, minutes % 60)
        if hours == 0 {
            return pick("\(minutes) min", "\(minutes)분")
        }
        if rest == 0 {
            return pick("\(hours) h", "\(hours)시간")
        }
        return pick("\(hours) h \(rest) min", "\(hours)시간 \(rest)분")
    }

    /// A stretch of speech, to the second: "12 s", "1 min 40 s".
    public func secondsLength(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 {
            return pick("\(total) s", "\(total)초")
        }
        return pick("\(total / 60) min \(total % 60) s", "\(total / 60)분 \(total % 60)초")
    }

    /// Lists format a date per row on every redraw, so formatters are made once and kept.
    private static let formatters = Mutex<[String: DateFormatter]>([:])

    private func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let locale = pick("en_US_POSIX", "ko_KR")
        let key = "\(locale)|\(calendar.identifier)|\(calendar.timeZone.identifier)|\(pattern)"
        return Self.formatters.withLock { cache in
            if let formatter = cache[key] {
                return formatter.string(from: date)
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: locale)
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = pattern
            cache[key] = formatter
            return formatter.string(from: date)
        }
    }
}
