//
//  MealsView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Prepared meals: batches you've cooked, with their portions and dates.
struct MealsView: View {
    @Query(sort: \PreparedMeal.preparedDate, order: .reverse) private var meals: [PreparedMeal]
    @Environment(\.now) private var now
    @State private var isCreatingMeal = false
    @State private var mealToEat: PreparedMeal?
    // What just left the kitchen, for the Undo banner.
    @State private var undoNotice: ResolvedNotice?

    // Active meals, soonest date first (undated last).
    private var activeMeals: [PreparedMeal] {
        meals.filter { $0.status == .active }.sorted { first, second in
            switch (first.daysRemaining(now: now), second.daysRemaining(now: now)) {
            case let (a?, b?): a < b
            case (.some, .none): true
            case (.none, .some): false
            default: first.preparedDate > second.preparedDate
            }
        }
    }

    private var pastMeals: [PreparedMeal] {
        meals.filter { $0.status != .active }
    }

    var body: some View {
        NavigationStack {
            List {
                if !activeMeals.isEmpty {
                    Section("In Your Kitchen") {
                        ForEach(activeMeals) { meal in
                            NavigationLink(value: meal) {
                                MealRow(meal: meal)
                            }
                            .swipeActions(edge: .leading) {
                                Button("Eat", systemImage: "fork.knife") { mealToEat = meal }
                                    .tint(.blue)
                            }
                        }
                    }
                }
                if !pastMeals.isEmpty {
                    Section("Past Meals") {
                        ForEach(pastMeals) { meal in
                            NavigationLink(value: meal) {
                                MealRow(meal: meal)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Meals")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Meal Prep", systemImage: "plus") { isCreatingMeal = true }
                }
            }
            .navigationDestination(for: PreparedMeal.self) { meal in
                MealDetailView(meal: meal) { notice in
                    withAnimation { undoNotice = notice }
                }
            }
            .undoBanner($undoNotice)
            .sheet(isPresented: $isCreatingMeal) {
                MealFormView()
            }
            .sheet(item: $mealToEat) { meal in
                EatPortionSheet(meal: meal)
            }
            .overlay {
                if meals.isEmpty {
                    ContentUnavailableView {
                        Label("No prepared meals", systemImage: "takeoutbag.and.cup.and.straw")
                    } description: {
                        Text("Record a meal-prep batch from items in your kitchen, or enter a meal by hand.")
                    } actions: {
                        Button("New Meal Prep") { isCreatingMeal = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}

struct MealRow: View {
    let meal: PreparedMeal
    @Environment(\.now) private var now
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let status = meal.expirationStatus(now: now)
        Group {
            if typeSize.isAccessibilitySize {
                // Stacked at the largest text sizes, like the Kitchen rows.
                VStack(alignment: .leading, spacing: 4) {
                    details
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        icon(status)
                        countdown(status)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    icon(status)
                        .frame(width: 28)
                    details
                    Spacer(minLength: 8)
                    countdown(status)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(meal.name)
                .font(.body.weight(.medium))
            Text(meal.status == .active
                 ? "\(meal.storageLocation.displayName) · \(meal.remainingText) left"
                 : meal.status.displayName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        // Wrap rather than cut off at large text sizes.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func icon(_ status: ExpirationStatus) -> some View {
        Image(systemName: meal.status == .active ? status.systemImage : "checkmark.circle")
            .font(.title3)
            .foregroundStyle(meal.status == .active ? status.tint : .secondary)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func countdown(_ status: ExpirationStatus) -> some View {
        if meal.status == .active {
            FreshnessText(text: meal.freshnessText(now: now))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(status == .expired ? Color.dangerText : status == .urgent ? .warningText : .secondary)
        }
    }
}
