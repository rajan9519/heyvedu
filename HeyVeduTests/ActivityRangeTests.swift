import Foundation
import Testing
@testable import HeyVedu

struct ActivityRangeTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test func pastYearIsFullOnAnyDay() throws {
        for offset in 0..<800 {
            let now = try #require(Self.calendar.date(byAdding: .day, value: offset, to: date(2027, 1, 2)))
            let range = try #require(ActivityRange(year: nil, now: now, calendar: Self.calendar))
            let days = range.weeks(calendar: Self.calendar).joined().compactMap { $0 }
            #expect(range.weekCount == 53)
            #expect(days.last == now)
            #expect((365...371).contains(days.count))
            #expect(Set(days).count == days.count)
        }
    }

    @Test func pastYearReachesIntoLastYear() throws {
        let range = try #require(ActivityRange(year: nil, now: date(2027, 1, 2), calendar: Self.calendar))
        #expect(range.first == date(2025, 12, 28))
        #expect(range.last == date(2027, 1, 2))
    }

    @Test func aChosenYearShowsOnlyThatYear() throws {
        let past = try #require(ActivityRange(year: 2026, now: date(2027, 1, 2), calendar: Self.calendar))
        #expect(past.weeks(calendar: Self.calendar).joined().compactMap { $0 }.count == 365)
        #expect(past.first == date(2026, 1, 1))
        #expect(past.last == date(2026, 12, 31))
        let current = try #require(ActivityRange(year: 2027, now: date(2027, 1, 2), calendar: Self.calendar))
        #expect(current.weeks(calendar: Self.calendar).joined().compactMap { $0 }.count == 365)
        #expect(current.last == date(2027, 12, 31))
        #expect(ActivityRange(year: 2028, now: date(2027, 1, 2), calendar: Self.calendar) == nil)
    }

    @Test func todaysColumnIsFound() throws {
        let calendar = Self.calendar
        let now = date(2027, 7, 14)
        for year in [nil, 2026, 2027] as [Int?] {
            let range = try #require(ActivityRange(year: year, now: now, calendar: calendar))
            let column = range.column(of: now.addingTimeInterval(3600), calendar: calendar)
            #expect(year == 2027 ? range.weeks(calendar: calendar)[column].contains(now) : column == range.weekCount - 1)
        }
    }

    @Test func monthNamesNeverOverlap() throws {
        for offset in 0..<800 {
            let now = try #require(Self.calendar.date(byAdding: .day, value: offset, to: date(2027, 1, 2)))
            let range = try #require(ActivityRange(year: nil, now: now, calendar: Self.calendar))
            let columns = ActivityRange.monthColumns(range.weeks(calendar: Self.calendar), calendar: Self.calendar).map(\.column)
            #expect(columns.count >= 11)
            #expect(zip(columns, columns.dropFirst()).allSatisfy { $1 - $0 > 2 })
        }
    }
}
