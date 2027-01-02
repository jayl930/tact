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
              folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
}

@Suite struct FindTests {
    /// Each of the last 7 days by name, then the rest of this month, then month by month.
    @Test func groupsByDayThenByMonth() {
        let now = day(12, 18, 15)
        let dates = [day(12, 18, 9), day(12, 17), day(12, 15), day(12, 12), day(12, 11), day(12, 4), day(11, 26), day(11, 13),
                     day(11, 2), day(11, 20, year: 2025)]
        let groups = TranscriptGroup.groups(dates.map(recording), byDay: false, now: now, calendar: calendar)
        #expect(groups.map(\.kind) == [.today, .yesterday, .day(day(12, 15, 0)), .day(day(12, 12, 0)), .thisMonth, .month(day(11, 1, 0)),
                                       .month(day(11, 1, 0, year: 2025))])
        #expect(groups.map(\.recordings.count) == [1, 1, 1, 1, 2, 3, 1])
        #expect(groups.map { $0.title(.korean, now: now, calendar: calendar) }
            == ["오늘", "어제", "12월 15일 화요일", "12월 12일 토요일", "이번 달", "11월", "2025년 11월"])
        #expect(groups.map { $0.title(.english, now: now, calendar: calendar) }
            == ["Today", "Yesterday", "Tuesday, 15 Dec", "Saturday, 12 Dec", "This Month", "November", "November 2025"])
        #expect(groups[5].showsCount && !groups[4].showsCount && !groups[2].showsCount)
        #expect(groups[4].rowsShowDate && groups[5].rowsShowDate && !groups[2].rowsShowDate && !groups[0].rowsShowDate)
    }

    /// Early in a month, the last days reach into the month before; there is no "this month" yet.
    @Test func theLastDaysCanBeLastMonth() {
        let now = day(12, 3, 9)
        let groups = TranscriptGroup.groups([day(12, 2), day(11, 30), day(11, 20)].map(recording), byDay: false, now: now,
                                            calendar: calendar)
        #expect(groups.map(\.kind) == [.yesterday, .day(day(11, 30, 0)), .month(day(11, 1, 0))])
    }

    /// Rows say a time as a time, and their day under a month.
    @Test func rowTimes() {
        let morning = day(12, 11, 10), evening = day(12, 11, 15)
        #expect(AppLanguage.korean.clock(morning, calendar: calendar) == "오전 10:00")
        #expect(AppLanguage.korean.clock(evening, calendar: calendar) == "오후 3:00")
        #expect(AppLanguage.english.clock(evening, calendar: calendar) == "3:00 PM")
        #expect(AppLanguage.korean.dayOfMonth(morning, calendar: calendar) == "11일 금요일")
        #expect(AppLanguage.english.dayOfMonth(morning, calendar: calendar) == "Fri 11")
    }

    @Test func groupsByDayWhenNarrowedToDays() {
        let groups = TranscriptGroup.groups([day(11, 13), day(11, 12, 9), day(11, 12, 16)].map(recording), byDay: true,
                                            now: day(12, 18), calendar: calendar)
        #expect(groups.map(\.recordings.count) == [1, 2])
        #expect(groups.allSatisfy { !$0.rowsShowDate })
        #expect(groups.first?.title(.korean, now: day(12, 18), calendar: calendar) == "11월 13일 금요일")
    }

    /// Only the first of a group is placed by the calendar: the ones at its edges still land right.
    @Test func groupsAreCutAtTheirEdges() {
        let dates = [day(12, 18, 0), day(12, 17, 23), day(12, 17, 0), day(12, 16, 23), day(12, 12, 0), day(12, 11, 23), day(12, 1, 0),
                     day(11, 30, 23), day(11, 1, 0), day(10, 31, 23)]
        let groups = TranscriptGroup.groups(dates.map(recording), byDay: false, now: day(12, 18, 15), calendar: calendar)
        #expect(groups.map(\.kind) == [.today, .yesterday, .day(day(12, 16, 0)), .day(day(12, 12, 0)), .thisMonth,
                                       .month(day(11, 1, 0)), .month(day(10, 1, 0))])
        #expect(groups.map(\.recordings.count) == [1, 2, 1, 1, 2, 2, 1])
    }

    /// In Cairo the clocks went forward at midnight, so that day began at 1:00 and has 23 hours.
    @Test func groupsAreOneEachWhenClocksChangeAtMidnight() throws {
        var cairo = Calendar(identifier: .gregorian)
        cairo.timeZone = try #require(TimeZone(identifier: "Africa/Cairo"))
        let at = { (day: Int, hour: Int) in cairo.date(from: DateComponents(year: 2026, month: 4, day: day, hour: hour)) ?? .distantPast }
        for today in 24...27 {
            let dates = (20...today).reversed().flatMap { [at($0, 15), at($0, 9)] }
            let groups = TranscriptGroup.groups(dates.map(recording), byDay: false, now: at(today, 18), calendar: cairo)
            #expect(Set(groups.map(\.kind)).count == groups.count)
            #expect(groups.flatMap(\.recordings).count == dates.count)
        }
    }

    @Test func daysTakeWholeDays() {
        let range = DayRange(day(11, 14, 18), day(11, 3, 9), calendar: calendar)
        #expect(range.first == day(11, 3, 0) && range.last == day(11, 14, 0))
        #expect(range.contains(day(11, 14, 23)))
        #expect(!range.contains(day(11, 15, 0)) && !range.contains(day(11, 2, 23)))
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
