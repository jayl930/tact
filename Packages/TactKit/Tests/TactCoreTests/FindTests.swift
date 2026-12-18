import Foundation
import Testing
@testable import TactCore

private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
    return calendar
}

private func day(_ month: Int, _ day: Int, _ hour: Int = 10, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
}

private func recording(_ date: Date) -> Recording {
    Recording(title: "t", meetingID: nil, startedAt: date, mode: .inPerson, language: "ko",
              folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
}

@Suite struct FindTests {
    /// Today, yesterday, the week and the month before by name; further back, month by month.
    @Test func groupsLikeNotes() {
        let now = day(12, 18, 15)
        let dates = [day(12, 18, 9), day(12, 17), day(12, 15), day(12, 11), day(12, 4), day(11, 26), day(11, 13), day(11, 2), day(10, 30)]
        let groups = TranscriptGroup.groups(dates.map(recording), byDay: false, now: now, calendar: calendar)
        #expect(groups.map(\.kind) == [.today, .yesterday, .lastWeek, .lastMonth, .month(day(11, 1, 0)), .month(day(10, 1, 0))])
        #expect(groups.map(\.recordings.count) == [1, 1, 2, 2, 2, 1])
        #expect(groups.map { $0.title(.korean, now: now, calendar: calendar) }
            == ["오늘", "어제", "지난 7일", "지난 30일", "2026년 11월", "2026년 10월"])
        #expect(groups[4].showsCount && !groups[3].showsCount && groups[3].rowsShowDate && !groups[0].rowsShowDate)
    }

    @Test func groupsByDayWhenNarrowedToDays() {
        let groups = TranscriptGroup.groups([day(11, 13), day(11, 12, 9), day(11, 12, 16)].map(recording), byDay: true,
                                            now: day(12, 18), calendar: calendar)
        #expect(groups.map(\.recordings.count) == [1, 2])
        #expect(groups.allSatisfy { !$0.rowsShowDate })
        #expect(groups.first?.title(.korean, now: day(12, 18), calendar: calendar) == "11월 13일 (금)")
    }

    @Test func daysTakeWholeDays() {
        let range = DayRange(day(11, 14, 18), day(11, 3, 9), calendar: calendar)
        #expect(range.first == day(11, 3, 0) && range.last == day(11, 14, 0))
        #expect(range.contains(day(11, 14, 23), calendar: calendar))
        #expect(!range.contains(day(11, 15, 0), calendar: calendar) && !range.contains(day(11, 2, 23), calendar: calendar))
        #expect(AppLanguage.korean.days(range, now: day(12, 18), calendar: calendar) == "11월 3일 – 14일")
        #expect(AppLanguage.english.days(range, now: day(12, 18), calendar: calendar) == "3 Nov – 14 Nov")
        let month = DayRange.month(of: day(11, 20), calendar: calendar)
        #expect(month.isMonth(calendar: calendar) && month.last == day(11, 30, 0))
        #expect(AppLanguage.korean.days(month, now: day(12, 18), calendar: calendar) == "2026년 11월")
    }

    @Test func filterByDaysAndFavoritesLeaveThemOut() {
        var filter = TranscriptFilter(days: DayRange(day(11, 3), day(11, 14)))
        #expect(filter.matches(recording(day(11, 10))) && !filter.matches(recording(day(11, 20))))
        filter.personIDs = [UUID()]
        let favorite = Favorite(name: "f", colorIndex: 0, filter: filter.withoutDays, position: 0)
        #expect(favorite.filter.days == nil && favorite.filter.personIDs == filter.personIDs)
        #expect(filter != filter.withoutDays && !filter.withoutDays.isEmpty)
    }
}
