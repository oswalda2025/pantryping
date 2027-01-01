//
//  ExpirationStatus.swift
//  Pantry Ping
//

import SwiftUI

// How urgently an item should be used. It's always calculated from a date and "now",
// never saved, so it can't go stale in the database.
// The Int raw value doubles as the sort order: most urgent first.
enum ExpirationStatus: Int, CaseIterable, Comparable {
    case expired
    case urgent
    case useSoon
    case fresh
    case noDate

    // Placeholder thresholds based on the user's own dates (not food-safety rules).
    init(daysRemaining: Int?) {
        // `guard let` unwraps the optional, or exits early if it's nil.
        guard let days = daysRemaining else {
            self = .noDate
            return
        }
        switch days {
        case ..<0: self = .expired
        case 0...1: self = .urgent
        case 2...3: self = .useSoon
        default: self = .fresh
        }
    }

    // Comparable lets us sort and compare statuses with `<`.
    static func < (lhs: ExpirationStatus, rhs: ExpirationStatus) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    // Whole calendar days from today until `date` (0 = today, -1 = yesterday).
    // Counting calendar days, not 24-hour blocks, keeps this correct across midnight
    // and daylight-saving changes. `now` and `calendar` are parameters so tests can fix them.
    nonisolated static func daysRemaining(until date: Date?, now: Date, calendar: Calendar = .current) -> Int? {
        guard let date else { return nil }
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        // Rounded, because a day can start an hour early or late (daylight saving, including
        // places that skip midnight). Cheaper than asking the calendar to count.
        return Int((day.timeIntervalSince(today) / 86_400).rounded())
    }

    // Plain-language text so urgency never depends on color alone.
    // A passed date says "Past date", not "Expired": many package dates are about quality,
    // not safety (the stricter advice for leftovers and thawed food lives in FoodState).
    // Suggested dates (from general guidance) get their own wording: passing a guidance date
    // doesn't mean the food is bad, and meeting it doesn't mean it's safe.
    // Frozen food's date is about quality only, since food kept frozen stays safe.
    static func label(daysRemaining days: Int, isSuggested: Bool = false, isFrozen: Bool = false) -> String {
        if isSuggested {
            switch days {
            case ..<0: return "Past suggested date"
            case 0: return "Today · suggested"
            case 1: return "Tomorrow · suggested"
            default: return "\(days) days left · suggested"
            }
        }
        if isFrozen {
            switch days {
            case ..<0: return "Past best-quality date"
            case 0: return "Best quality by today"
            case 1: return "Best quality by tomorrow"
            default: return "Best quality · \(days) days left"
            }
        }
        switch days {
        case ..<(-13): return "Past date · 2+ weeks ago"
        case -1: return "Past date · yesterday"
        case ..<0: return "Past date · \(-days) days ago"
        case 0: return "Expires today"
        case 1: return "Expires tomorrow"
        default: return "\(days) days left"
        }
    }

    var systemImage: String {
        switch self {
        case .expired: "xmark.octagon.fill"
        case .urgent: "exclamationmark.triangle.fill"
        case .useSoon: "clock.fill"
        case .fresh: "checkmark.circle.fill"
        case .noDate: "calendar"
        }
    }

    // Text color that stays readable on white: only the two alarming states are colored.
    // (Yellow text on a white background is too faint to read.)
    var textColor: Color {
        switch self {
        case .expired: .dangerText
        case .urgent: .warningText
        default: .primary
        }
    }

    var tint: Color {
        switch self {
        case .expired: .red
        case .urgent: .orange
        case .useSoon: .yellow
        case .fresh: .green
        case .noDate: .secondary
        }
    }
}
