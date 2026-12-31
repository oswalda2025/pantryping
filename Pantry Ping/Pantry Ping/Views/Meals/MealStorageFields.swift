//
//  MealStorageFields.swift
//  Pantry Ping
//

import SwiftUI

// Storage + use-by fields shared by the new-meal and edit-meal forms, including the
// "Use suggestion" option for refrigerated meals.
struct MealStorageFields: View {
    @Binding var storage: StorageLocation
    let preparedDate: Date
    @Binding var hasUseByDate: Bool
    @Binding var useByDate: Date
    @Binding var source: ExpirationSource
    // Whether any ingredient was past its date, and whether a date may still be suggested.
    var ingredientDates = IngredientDates()
    // The meal being edited (nil for a new one). Moving it in or out of the freezer means its
    // old date no longer fits.
    var savedMeal: PreparedMeal?
    @State private var dateRule: FreezerDateRule
    @Environment(\.now) private var now
    // The exact day that was filled in from the suggestion. A date only stays "suggested"
    // while it's still exactly this day.
    @State private var appliedSuggestionDate: Date?

    init(storage: Binding<StorageLocation>, preparedDate: Date, hasUseByDate: Binding<Bool>,
         useByDate: Binding<Date>, source: Binding<ExpirationSource>, savedMeal: PreparedMeal? = nil, ingredientDates: IngredientDates = IngredientDates()) {
        self.ingredientDates = ingredientDates
        self.savedMeal = savedMeal
        _dateRule = State(initialValue: FreezerDateRule(savedDate: savedMeal?.expirationDate))
        _storage = storage
        self.preparedDate = preparedDate
        _hasUseByDate = hasUseByDate
        _useByDate = useByDate
        _source = source
        _appliedSuggestionDate = State(initialValue: source.wrappedValue == .suggested ? useByDate.wrappedValue : nil)
    }

    private var suggestion: StorageSuggestion? {
        guard ingredientDates.allowsSuggestion else { return nil }
        guard let savedMeal else { return StorageGuidance.suggestion(forPreparedMealIn: storage) }
        return savedMeal.suggestion(movingTo: storage, now: now)?.suggestion
    }

    private var suggestionStart: Date {
        savedMeal?.suggestion(movingTo: storage, now: now)?.start ?? preparedDate
    }

    private var crossesFreezer: Bool { savedMeal?.crossesFreezer(movingTo: storage) ?? false }
    private var keepsPassedDate: Bool { savedMeal?.keepsDateWhenMoved(now: now) ?? false }

    private var moveNote: String? {
        guard crossesFreezer, let savedMeal else { return nil }
        return StorageGuidance.mealMoveNote(to: storage, hasDate: dateRule.isDateTurnedOff,
                                            datePassed: keepsPassedDate, isSuggested: savedMeal.expirationSource == .suggested)
    }

    var body: some View {
        Section("Stored In") {
            Picker("Stored In", selection: $storage) {
                ForEach(StorageLocation.allCases) { location in
                    Text(location.displayName).tag(location)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // Attached here, not below: rows that are off screen may not be loaded.
            .onChange(of: storage) { _, _ in
                let wasTurnedOff = dateRule.isDateTurnedOff && !hasUseByDate
                withAnimation {
                    dateRule.update(crossesFreezer: crossesFreezer, keepsDate: keepsPassedDate,
                                    hasDate: &hasUseByDate, date: &useByDate)
                }
                if wasTurnedOff && hasUseByDate {
                    // Moved back: the saved date returns exactly as it was, "suggested" included.
                    source = savedMeal?.expirationSource ?? .entered
                    appliedSuggestionDate = source == .suggested ? useByDate : nil
                    // Unless an ingredient is risky: then a date isn't suggested again.
                    if source == .suggested && !ingredientDates.allowsSuggestion {
                        source = .entered
                        appliedSuggestionDate = nil
                        withAnimation { hasUseByDate = false }
                    }
                } else if !keepsPassedDate {
                    // A passed date survives every move; otherwise Pantry, then Freezer, erased it.
                    refreshSuggestion()
                }
            }
            if storage == .freezer {
                Text(StorageGuidance.freezerNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let moveNote {
                Text(moveNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        // On its own, not beside the suggestion: a freezer or pantry meal has none, and freezing
        // doesn't make old food safe either.
        if let warning = ingredientDates.warning(hasSuggestion: suggestion != nil,
                                                 showsSuggestedDate: hasUseByDate && source == .suggested) {
            Section {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Color.warningText)
            }
        }

        if let suggestion {
            Section {
                Text(suggestion.message).font(.callout)
                Button("Use Suggestion: \(suggestion.date(from: suggestionStart).formatted(date: .abbreviated, time: .omitted))") {
                    applySuggestion()
                }
            } header: {
                Text("General Guidance · \(suggestion.source)")
            } footer: {
                Text(StorageGuidance.caveat)
            }
        }

        Section("Use By") {
            Toggle("Use-by date", isOn: $hasUseByDate.animation())
            if hasUseByDate {
                AdaptiveStack {
                    DatePicker("Date", selection: $useByDate, displayedComponents: .date)
                    if source == .suggested { SuggestedTag() }
                }
            }
        }
        // Editing a suggested date by hand makes it the user's own date.
        .onChange(of: useByDate) { _, newDate in
            if source == .suggested,
               !(appliedSuggestionDate.map { Calendar.current.isDate(newDate, inSameDayAs: $0) } ?? false) {
                source = .entered
                appliedSuggestionDate = nil
            }
        }
        // A suggestion depends on where the meal is stored and when it was made. If either
        // changes, recompute it — or remove it when the new storage has no general rule.
        .onChange(of: preparedDate) { _, _ in refreshSuggestion() }
    }

    private func applySuggestion() {
        guard let suggestion else { return }
        let date = suggestion.date(from: suggestionStart)
        appliedSuggestionDate = date
        source = .suggested
        withAnimation {
            useByDate = date
            hasUseByDate = true
        }
    }

    private func refreshSuggestion() {
        guard source == .suggested else { return }
        if crossesFreezer && keepsPassedDate { return }
        if suggestion != nil {
            applySuggestion()
        } else {
            appliedSuggestionDate = nil
            source = .entered
            withAnimation { hasUseByDate = false }
        }
    }
}
