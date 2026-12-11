import Foundation

// ---------------------------------------------------------------------------
// Display-timezone helpers. The menu popover can show all times (and compute
// day boundaries) in UTC, India, Germany, Portugal or system local time.
// ---------------------------------------------------------------------------

enum DisplayTZ: String, CaseIterable, Identifiable {
    case local = ""
    case utc = "UTC"
    case india = "Asia/Kolkata"
    case germany = "Europe/Berlin"
    case portugal = "Europe/Lisbon"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local:    return "System time"
        case .utc:      return "UTC"
        case .india:    return "India"
        case .germany:  return "Germany"
        case .portugal: return "Portugal"
        }
    }

    /// nil means "system local".
    var zone: TimeZone? {
        rawValue.isEmpty ? nil : TimeZone(identifier: rawValue)
    }

    static func match(_ id: String) -> DisplayTZ {
        allCases.first { $0.rawValue == id } ?? .local
    }

    /// Short zone abbreviation for right now, e.g. "IST", "UTC", "CET".
    var abbrev: String {
        let f = DateFormatter()
        f.dateFormat = "zzz"
        f.timeZone = zone ?? .current
        return f.string(from: Date())
    }
}

/// Date/time formatting and day-boundary math in an optional display
/// timezone (nil = system local).
struct DayFmt {
    var timeZone: TimeZone?

    init(timeZone: TimeZone? = nil) { self.timeZone = timeZone }

    var calendar: Calendar {
        var c = Calendar.current
        if let timeZone { c.timeZone = timeZone }
        return c
    }

    func startOfDay(for date: Date) -> Date { calendar.startOfDay(for: date) }

    func day(byAdding value: Int, to date: Date, component: Calendar.Component = .day) -> Date? {
        calendar.date(byAdding: component, value: value, to: date)
    }

    /// First instant of the month containing `date`.
    func monthStart(of date: Date) -> Date? {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date))
    }

    /// "yyyy-MM-dd" in the display timezone — used as a day key.
    func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        f.timeZone = calendar.timeZone
        return f.string(from: date)
    }

    /// "Friday, 11 December" in the display timezone.
    func dayLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEEE, d MMMM"
        f.timeZone = calendar.timeZone
        return f.string(from: date)
    }

    /// "December 2026" in the display timezone.
    func monthTitle(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        f.timeZone = calendar.timeZone
        return f.string(from: date)
    }

    func isSameDay(_ a: Date, _ b: Date) -> Bool {
        calendar.isDate(a, inSameDayAs: b)
    }
}
