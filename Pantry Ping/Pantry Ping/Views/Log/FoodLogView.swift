//
//  FoodLogView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// The personal daily food log. Only usage marked "Ate" appears here — food used in
// meal prep or for other things never counts toward what you ate.
struct FoodLogView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.now) private var now
    @State private var day = Date.now

    private var isToday: Bool {
        Calendar.current.isDate(day, inSameDayAs: now)
    }

    var body: some View {
        NavigationStack {
            EatenOnDay(day: day) { entries in
                log(of: entries)
            }
            .navigationTitle("Food Log")
            .onChange(of: now) { oldNow, newNow in
                // Follow the calendar forward if the log was showing "today".
                if Calendar.current.isDate(day, inSameDayAs: oldNow) { day = newNow }
            }
        }
    }

    private func log(of entries: [UsageEntry]) -> some View {
        // `reduce(into:)` walks the array, updating one running value as it goes.
        let total = entries.reduce(into: NutritionTotal()) { $0.add($1.nutrition) }
        return List {
            Section {
                daySwitcher
            }

            // A row, not an overlay: an overlay covers the day buttons at large text.
            if entries.isEmpty {
                ContentUnavailableView(
                    isToday ? "Nothing logged today" : "Nothing logged",
                    systemImage: "fork.knife",
                    description: Text("When you use some food or eat a portion and choose “Ate”, it shows up here.")
                )
                .listRowBackground(Color.clear)
            }

            if !entries.isEmpty {
                Section {
                    LabeledContent("Calories", value: total.calories.text(unit: "kcal", digits: 0))
                    LabeledContent("Carbohydrates", value: total.carbs.text(unit: "g", digits: 1))
                    LabeledContent("Protein", value: total.protein.text(unit: "g", digits: 1))
                    LabeledContent("Fat", value: total.fat.text(unit: "g", digits: 1))
                } header: {
                    Text("Total")
                } footer: {
                    if total.calories.missing + total.carbs.missing + total.protein.missing + total.fat.missing > 0 {
                        Text("A “+” means some foods don't have that value entered, so the real total is higher.")
                    }
                }

                Section {
                    ForEach(entries) { entry in
                        LogRow(entry: entry)
                            .swipeActions {
                                Button("Undo", systemImage: "arrow.uturn.backward", role: .destructive) {
                                    withAnimation { entry.undo(in: modelContext) }
                                }
                            }
                    }
                } header: {
                    Text("Eaten")
                } footer: {
                    Text("Swipe left to undo an entry. The amount goes back to its item or meal, if it still exists.")
                }
            }
        }
    }

    private var daySwitcher: some View {
        HStack {
            dayButton("Previous Day", systemImage: "chevron.left", by: -1)
            Spacer()
            Text(dayTitle)
                .font(.headline)
            Spacer()
            dayButton("Next Day", systemImage: "chevron.right", by: 1)
                .disabled(isToday)
        }
        .buttonStyle(.borderless)
    }

    private func dayButton(_ title: String, systemImage: String, by days: Int) -> some View {
        Button {
            day = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                // 44 points: the smallest size that's easy to tap.
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
    }

    private var dayTitle: String {
        if isToday { return "Today" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now),
           Calendar.current.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return day.formatted(date: .abbreviated, time: .omitted)
    }
}

// Reads one day of the log, so it stays quick however many years it covers.
private struct EatenOnDay<Content: View>: View {
    @Query private var entries: [UsageEntry]
    private let content: ([UsageEntry]) -> Content

    init(day: Date, @ViewBuilder content: @escaping ([UsageEntry]) -> Content) {
        _entries = Query(UsageEntry.eaten(on: day))
        self.content = content
    }

    var body: some View { content(entries) }
}

extension UsageEntry {
    // What was eaten on one calendar day, newest first.
    static func eaten(on day: Date, calendar: Calendar = .current) -> FetchDescriptor<UsageEntry> {
        // The calendar's own bounds: a day isn't always 24 hours, or even starts at midnight.
        let bounds = calendar.dateInterval(of: .day, for: day) ?? DateInterval(start: day, duration: 0)
        let start = bounds.start, end = bounds.end
        // The string matches UsageReason.ate.rawValue (#Predicate can't call enum code).
        return FetchDescriptor(predicate: #Predicate { $0.reasonRaw == "ate" && $0.date >= start && $0.date < end },
                               sortBy: [SortDescriptor(\.date, order: .reverse)])
    }
}

private struct LogRow: View {
    let entry: UsageEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(entry.itemName)
                    .font(.body.weight(.medium))
                Spacer()
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(entry.amountText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(NutritionFormat.summary(entry.nutrition) ?? "Nutrition not entered")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
