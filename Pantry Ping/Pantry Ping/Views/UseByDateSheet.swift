//
//  UseByDateSheet.swift
//  Pantry Ping
//

import SwiftUI

// A small sheet for changing an item's use-by date — either as part of a food-state
// change (Open, Cook, Freeze, Thaw) or on its own ("Still have it?", "Add a use-by date?").
// It shows general guidance but never fills in a duration for the user.
struct UseByDateSheet: View {
    let item: GroceryItem
    // nil = only updating the date, without changing the food state.
    let newState: FoodState?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.now) private var now

    @State private var hasDate: Bool
    @State private var date: Date
    // Whether the chosen date came from general guidance. It stays "suggested" only
    // while the date is exactly the suggested one; editing it makes it the user's own.
    @State private var source = ExpirationSource.entered
    @State private var appliedSuggestionDate: Date?
    // Blocks a second tap from adding a second line to the item's history.
    @State private var isSaving = false

    private var suggestion: StorageSuggestion? {
        // Food past its date before freezing doesn't get a fresh one by thawing.
        if keepsPassedDate { return nil }
        return newState.flatMap { item.suggestion(for: $0, now: now) }
    }

    // Freezing doesn't reset food: a date that passed before freezing still counts.
    private let keepsPassedDate: Bool

    init(item: GroceryItem, newState: FoodState?) {
        self.item = item
        self.newState = newState
        let keepsPassedDate = switch newState {
        case .frozen: item.expirationStatus(now: .now) == .expired
        case .thawed: item.datePassedBeforeFreezing()
        default: false
        }
        self.keepsPassedDate = keepsPassedDate
        if let newState {
            // Opening keeps the package date; other changes start with no date.
            _hasDate = State(initialValue: keepsPassedDate || newState.keepsExistingDateByDefault && item.expirationDate != nil)
        } else {
            _hasDate = State(initialValue: true)
        }
        if let newState, keepsPassedDate || newState.keepsExistingDateByDefault, let existing = item.expirationDate {
            // Keeping the package date means keeping it exactly — even if it has passed.
            _date = State(initialValue: existing)
        } else {
            // A new date starts on the current one if it's still ahead, otherwise today.
            _date = State(initialValue: max(item.expirationDate ?? .now, .now))
        }
    }

    private var title: String {
        if let newState {
            return "\(newState.actionName) \(item.name)"
        }
        return "Update Use-By Date"
    }

    private var guidance: String {
        if let newState {
            return newState.guidance(from: item.foodState)
        }
        if item.expirationStatus(now: now) == .expired {
            return item.pastDateGuidance
        }
        return "Set the date you plan to use this by. Check the label if you're not sure."
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(guidance, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if keepsPassedDate {
                        Label("Its date has already passed. Freezing doesn't reset food, so the date is kept.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout)
                    }
                    if newState == .cooked && item.expirationStatus(now: now) == .expired {
                        Label("Its date has passed. \(StorageGuidance.cookingWarning)",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(Color.warningText)
                    }
                }

                if let suggestion {
                    Section {
                        Text(suggestion.message)
                            .font(.callout)
                        Button("Use Suggestion: \(suggestion.date(from: now).formatted(date: .abbreviated, time: .omitted))") {
                            let suggested = suggestion.date(from: now)
                            withAnimation {
                                date = suggested
                                hasDate = true
                            }
                            appliedSuggestionDate = suggested
                            source = .suggested
                        }
                    } header: {
                        Text("General Guidance · \(suggestion.source)")
                    } footer: {
                        Text(StorageGuidance.caveat)
                    }
                }

                Section {
                    Toggle("Set a use-by date", isOn: $hasDate.animation())
                    if hasDate {
                        AdaptiveStack {
                            DatePicker("Use by", selection: $date, displayedComponents: .date)
                            if source == .suggested { SuggestedTag() }
                        }
                    }
                } footer: {
                    if let newState, newState != .opened, !hasDate {
                        Text("Without a date, Pantry Ping will show how long ago it was \(newState.displayName.lowercased()).")
                    }
                }

                if let location = newState?.impliedLocation, location != item.storageLocation {
                    Section {
                        Label("Moves to \(location.displayName)", systemImage: "arrow.right.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(newState?.actionName ?? "Save", action: confirm)
                }
            }
        }
        // Detents let the sheet stop at half height.
        .presentationDetents([.medium, .large])
        // Any change away from the suggested day makes it the user's own date.
        .onChange(of: date) { _, newDate in
            if let applied = appliedSuggestionDate, !Calendar.current.isDate(newDate, inSameDayAs: applied) {
                source = .entered
            }
        }
    }

    private func confirm() {
        guard !isSaving else { return }
        isSaving = true
        let chosenDate = hasDate ? date : nil
        // A passed date that's kept stays exactly what it was, "suggested" included.
        let source = keepsPassedDate && CalendarDay.isSame(chosenDate, item.expirationDate) ? item.expirationSource : source
        withAnimation {
            if let newState {
                item.changeFoodState(to: newState, newExpirationDate: chosenDate, source: source, on: now)
            } else {
                item.setUseByDate(chosenDate, isCorrection: false, source: source)
            }
        }
        dismiss()
    }
}
