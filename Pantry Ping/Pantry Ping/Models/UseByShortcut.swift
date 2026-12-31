//
//  UseByShortcut.swift
//  Pantry Ping
//

import Foundation

// One-tap use-by dates next to the date picker. The short ones match typical fresh food;
// "1 month+" and "3 months+" are for long-lasting packaged food (cans, cereal, pasta sauce)
// whose printed date is far away, so they sit at the bottom of the Kitchen without early
// reminders. Tapping one is the user choosing that date — like typing it — so it's an
// entered date, never a "suggested" one, and it doesn't claim the food lasts forever.
enum UseByShortcut: String, CaseIterable, Identifiable {
    case today, threeDays, oneWeek, twoWeeks, oneMonth, threeMonths

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .threeDays: "+3 days"
        case .oneWeek: "+1 week"
        case .twoWeeks: "+2 weeks"
        case .oneMonth: "1 month+"
        case .threeMonths: "3 months+"
        }
    }

    // The use-by day it sets. Months are calendar months (Jan 31 + 1 month = Feb 28/29).
    func date(from now: Date, calendar: Calendar = .current) -> Date {
        let component: (Calendar.Component, Int) = switch self {
        case .today: (.day, 0)
        case .threeDays: (.day, 3)
        case .oneWeek: (.day, 7)
        case .twoWeeks: (.day, 14)
        case .oneMonth: (.month, 1)
        case .threeMonths: (.month, 3)
        }
        let day = calendar.date(byAdding: component.0, value: component.1, to: now) ?? now
        return CalendarDay.noon(day, calendar: calendar)
    }
}
