import Foundation

/// Which public-holiday calendar scheduled cleans should skip. Only Italy is filled in.
public enum HolidayRegion: String, Sendable, CaseIterable {
    case italy
}

public struct HolidayCalendar: Sendable {
    public let region: HolidayRegion
    public init(region: HolidayRegion = .italy) { self.region = region }

    /// English name of the public holiday on that calendar day, if the region observes one.
    public func holidayName(on date: Date, calendar: Calendar) -> String? {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        switch region {
        case .italy:
            return Self.italianHoliday(year: year, month: month, day: day)
        }
    }

    public func isHoliday(_ date: Date, calendar: Calendar) -> Bool {
        holidayName(on: date, calendar: calendar) != nil
    }

    private static func italianHoliday(year: Int, month: Int, day: Int) -> String? {
        switch (month, day) {
        case (1, 1): return "New Year’s Day"
        case (1, 6): return "Epiphany"
        case (4, 25): return "Liberation Day"
        case (5, 1): return "Labour Day"
        case (6, 2): return "Republic Day"
        case (8, 15): return "Assumption Day"
        case (11, 1): return "All Saints’ Day"
        case (12, 8): return "Immaculate Conception"
        case (12, 25): return "Christmas"
        case (12, 26): return "St Stephen’s Day"
        default:
            guard let easter = easterMonday(year: year), easter.month == month, easter.day == day else { return nil }
            return "Easter Monday"
        }
    }

    /// Gregorian Easter Monday. Italy observes the Monday, not Easter Sunday, as the public holiday.
    static func easterMonday(year: Int) -> (month: Int, day: Int)? {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = month
        components.day = day
        guard let sunday = components.date, let monday = components.calendar?.date(byAdding: .day, value: 1, to: sunday) else { return nil }
        let parts = components.calendar?.dateComponents([.month, .day], from: monday)
        guard let mondayMonth = parts?.month, let mondayDay = parts?.day else { return nil }
        return (mondayMonth, mondayDay)
    }
}
