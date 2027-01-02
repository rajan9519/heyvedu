import Foundation

/// The days shown by Home's activity calendar: the past year, or one calendar year.
struct ActivityRange: Equatable {
    let first: Date
    let last: Date
    /// The start of the week holding `first`.
    let firstWeek: Date
    let weekCount: Int

    /// With no `year`, this week and the 52 before it, so the calendar is full on any date.
    /// A `year` is shown whole, its coming days empty, as on GitHub; nil if it hasn't started.
    init?(year: Int?, now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        func weekStart(_ date: Date) -> Date { calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date }
        if let year {
            guard let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                  let nextYear = calendar.date(byAdding: .year, value: 1, to: first),
                  let lastOfYear = calendar.date(byAdding: .day, value: -1, to: nextYear),
                  first <= today else { return nil }
            self.first = first
            last = lastOfYear
        } else {
            guard let first = calendar.date(byAdding: .day, value: -52 * 7, to: weekStart(today)) else { return nil }
            self.first = first
            last = today
        }
        firstWeek = weekStart(first)
        weekCount = (calendar.dateComponents([.day], from: firstWeek, to: last).day ?? 0) / 7 + 1
    }

    /// One array of seven days per week, oldest first; nil for days outside the range.
    func weeks(calendar: Calendar = .current) -> [[Date?]] {
        (0..<weekCount).map { week in
            (0..<7).map { weekday in
                guard let date = calendar.date(byAdding: .day, value: week * 7 + weekday, to: firstWeek),
                      date >= first, date <= last else { return nil }
                return date
            }
        }
    }

    /// The column holding `date`, or the last one if it's later.
    func column(of date: Date, calendar: Calendar = .current) -> Int {
        min(weekCount - 1, max(0, (calendar.dateComponents([.day], from: firstWeek, to: date).day ?? 0) / 7))
    }

    /// The columns where a month starts. Skips one too close to the next, or to the end, for
    /// its name to fit, as with the few days left of the first month.
    static func monthColumns(_ weeks: [[Date?]], calendar: Calendar = .current) -> [(column: Int, first: Date)] {
        var starts: [(column: Int, first: Date)] = []
        var previous: Int?
        for (column, week) in weeks.enumerated() {
            guard let first = week.compactMap({ $0 }).first else { continue }
            let month = calendar.component(.month, from: first)
            if month != previous { starts.append((column, first)) }
            previous = month
        }
        return starts.enumerated().filter { index, start in
            if index + 1 < starts.count { return starts[index + 1].column - start.column > 2 }
            return index == 0 || weeks.count - start.column > 1
        }.map(\.element)
    }
}
