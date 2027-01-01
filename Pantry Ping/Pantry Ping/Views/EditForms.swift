//
//  EditForms.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Edits one package: where it's stored, its price, dates, and notes.
// The product's own details (name, nutrition, photo) are edited in EditProductView.
struct EditPackageView: View {
    let item: GroceryItem

    @Environment(\.dismiss) private var dismiss

    @State private var location: StorageLocation
    @State private var price: NumberEntry<Decimal>
    // Starts off only for packages whose purchase date was never entered.
    @State private var hasPurchaseDate: Bool
    @State private var purchaseDate: Date
    @State private var hasUseByDate: Bool
    @State private var useByDate: Date
    @State private var notes: String
    @State private var errorMessage: String?
    // Only asked when food leaves the freezer without ever having been marked Frozen.
    @State private var wasFrozen = true
    @State private var dateRule: FreezerDateRule
    @Environment(\.now) private var now
    @ScaledMetric(relativeTo: .body) private var priceWidth = 90

    // `_name = State(initialValue:)` sets a @State property's starting value from the item.
    init(item: GroceryItem) {
        self.item = item
        _location = State(initialValue: item.storageLocation)
        _price = State(initialValue: NumberEntry(item.price))
        _hasPurchaseDate = State(initialValue: item.purchaseDateKnown)
        _purchaseDate = State(initialValue: item.knownPurchaseDate ?? .now)
        _hasUseByDate = State(initialValue: item.expirationDate != nil)
        _useByDate = State(initialValue: item.expirationDate ?? .now)
        _notes = State(initialValue: item.notes)
        _dateRule = State(initialValue: FreezerDateRule(savedDate: item.expirationDate))
    }

    // What the picked location does to the food (freezing or thawing it), if anything.
    private var newState: FoodState? {
        let state = item.stateChange(movingTo: location)
        return state == .thawed && item.isInFreezerWithoutBeingFrozen && !wasFrozen ? nil : state
    }

    // A date that passed before the food was frozen still counts, so moving never turns it off.
    private var keepsPassedDate: Bool {
        newState == .frozen ? item.expirationStatus(now: now) == .expired : item.datePassedBeforeFreezing()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Stored In") {
                    Picker("Stored In", selection: $location) {
                        ForEach(StorageLocation.allCases) { location in
                            Text(location.displayName).tag(location)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: newState) { _, newState in
                        withAnimation {
                            dateRule.update(crossesFreezer: newState != nil, keepsDate: keepsPassedDate,
                                            hasDate: &hasUseByDate, date: &useByDate)
                        }
                    }
                    if item.stateChange(movingTo: location) == .thawed && item.isInFreezerWithoutBeingFrozen {
                        Toggle("This food was frozen", isOn: $wasFrozen)
                    }
                    if let newState {
                        Text(StorageGuidance.moveNote(for: newState, from: item.foodState, to: location,
                                                      hasDate: dateRule.isDateTurnedOff, datePassed: keepsPassedDate))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle("Use-by date", isOn: $hasUseByDate.animation())
                    if hasUseByDate {
                        DatePicker("Date", selection: $useByDate, displayedComponents: .date)
                    }
                    UseByShortcuts(date: $useByDate, hasDate: $hasUseByDate)
                } header: {
                    Text("Use By")
                } footer: {
                    if hasUseByDate && hasPurchaseDate
                        && Calendar.current.startOfDay(for: useByDate) < Calendar.current.startOfDay(for: purchaseDate) {
                        Text("The use-by date is before the purchase date — double-check it.")
                            .foregroundStyle(Color.warningText)
                    } else if item.expirationSource == .suggested {
                        Text("The current date is a suggestion from general guidance. Changing it makes it your own date.")
                    }
                }

                Section {
                    FormRowLayout {
                        Text("Price")
                    } value: {
                        Text(Money.symbol).foregroundStyle(.secondary)
                        TextField("Optional", text: $price.text)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: priceWidth)
                            .accessibilityLabel("Price")
                    }
                    if !item.purchaseDateKnown {
                        Toggle("Purchase date", isOn: $hasPurchaseDate.animation())
                    }
                    if hasPurchaseDate {
                        DatePicker("Purchased", selection: $purchaseDate, in: ...Date.now, displayedComponents: .date)
                    }
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                }
            }
            .navigationTitle("Edit \(item.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .problemAlert($errorMessage)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
    }

    private func save() {
        if let problem = price.problem("Price", .zeroOrMore) {
            errorMessage = problem
            return
        }
        item.price = price.value
        // An unknown purchase date stays unknown until the user actually enters one.
        if hasPurchaseDate {
            item.purchaseDate = CalendarDay.noon(purchaseDate)
            item.purchaseDateKnown = true
        }
        item.notes = notes
        item.applyEdit(location: location, useByDate: hasUseByDate ? useByDate : nil,
                       changesFoodState: newState != nil)
        dismiss()
    }
}

// Edits a saved product's reusable details. Changes apply to every package of it.
struct EditProductView: View {
    let product: Product

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls
    @State private var draft: ProductDraft
    @State private var errorMessage: String?

    init(product: Product) {
        self.product = product
        _draft = State(initialValue: ProductDraft(product: product))
    }

    var body: some View {
        NavigationStack {
            Form {
                ProductFields(draft: $draft)
                if product.losesServings(changingTo: draft.servingSizeEntry.valueOrSaved, draft.servingUnit) {
                    Section {
                        Label("With this serving size, items you've already bought will lose their servings and nutrition.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(Color.warningText)
                    }
                }
            }
            .navigationTitle("Edit Saved Product")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .problemAlert($errorMessage)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let problem = draft.problem(in: mode) {
                            errorMessage = problem
                        } else {
                            draft.apply(to: product)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
