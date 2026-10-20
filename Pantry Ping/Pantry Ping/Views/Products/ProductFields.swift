//
//  ProductFields.swift
//  Pantry Ping
//

import SwiftUI

// The editable details of a saved product, held as text while the form is open.
// Only the name is required; blank numbers are saved as "not entered" (nil), never 0.
struct ProductDraft {
    var name = ""
    var category = GroceryCategory.other
    var photoData: Data?
    var servingSizeText = ""
    var servingUnit = MeasureUnit.gram
    var servingsPerPackageText = ""
    var caloriesText = ""
    var carbsText = ""
    var proteinText = ""
    var fatText = ""
    var barcode: String?
    // Where the nutrition came from, and the exact numbers it gave. If the user changes
    // any number, the source becomes "entered by you".
    var lookupSource: NutritionDataSource?
    var lookedUpNutrition: NutritionFacts?

    init(name: String = "") {
        self.name = name
    }

    // Pre-filled from a barcode lookup.
    init(lookup: FoodLookupResult) {
        name = lookup.name
        barcode = lookup.barcode
        servingSizeText = NumberInput.text(lookup.servingSize)
        servingUnit = lookup.servingUnit
        caloriesText = Self.text(lookup.nutrition.calories)
        carbsText = Self.text(lookup.nutrition.carbs)
        proteinText = Self.text(lookup.nutrition.protein)
        fatText = Self.text(lookup.nutrition.fat)
        lookupSource = lookup.source
        // Compare against the rounded numbers shown, so untouched fields still count as looked up.
        lookedUpNutrition = nutrition
    }

    // Nutrition from a database is rounded to one decimal for the form.
    private static func text(_ value: Double?) -> String {
        value.map { Quantity.number($0, maxFractionDigits: 1) } ?? ""
    }

    var nutritionSource: NutritionDataSource? {
        if nutrition.isEmpty { return nil }
        if let lookupSource, nutrition == lookedUpNutrition { return lookupSource }
        return .entered
    }

    init(product: Product) {
        name = product.name
        category = product.category
        photoData = product.photoData
        servingSizeText = NumberInput.text(product.servingSize)
        servingUnit = product.servingUnit ?? .gram
        servingsPerPackageText = NumberInput.text(product.servingsPerPackage)
        caloriesText = NumberInput.text(product.calories)
        carbsText = NumberInput.text(product.carbs)
        proteinText = NumberInput.text(product.protein)
        fatText = NumberInput.text(product.fat)
        barcode = product.barcode
        lookupSource = product.nutritionSource
        lookedUpNutrition = product.nutrition
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var servingSize: Double? { positive(servingSizeText) }
    var servingsPerPackage: Double? { positive(servingsPerPackageText) }

    var nutrition: NutritionFacts {
        NutritionFacts(
            calories: NumberInput.double(caloriesText),
            carbs: NumberInput.double(carbsText),
            protein: NumberInput.double(proteinText),
            fat: NumberInput.double(fatText)
        )
    }

    var hasServingOrNutrition: Bool {
        !servingSizeText.isEmpty || !servingsPerPackageText.isEmpty || !nutrition.isEmpty
    }

    // A message explaining what's wrong, or nil when the draft can be saved.
    var problem: String? {
        if trimmedName.isEmpty { return "Enter a name." }
        let numbers = [servingSizeText, servingsPerPackageText, caloriesText, carbsText, proteinText, fatText]
        for text in numbers where !text.isEmpty {
            guard let value = NumberInput.double(text) else { return "“\(text)” isn't a number." }
            if value < 0 { return "Numbers can't be negative." }
        }
        return nil
    }

    func apply(to product: Product) {
        // Changing the label serving must not change how much is in packages already bought.
        if product.servingSize != servingSize || product.servingUnit != (servingSize == nil ? nil : servingUnit) {
            product.pinServingPackagesToMeasuredUnits()
        }
        product.name = trimmedName
        product.category = category
        product.photoData = photoData
        product.servingSize = servingSize
        product.servingUnit = servingSize == nil ? nil : servingUnit
        product.servingsPerPackage = servingsPerPackage
        product.nutrition = nutrition
        product.nutritionSource = nutritionSource
        if let barcode, !barcode.isEmpty {
            product.barcode = barcode
        }
        // Keep each package's copy of the name in sync.
        for package in product.packages ?? [] {
            package.name = product.name
            package.category = product.category
        }
    }

    private func positive(_ text: String) -> Double? {
        guard let value = NumberInput.double(text), value > 0 else { return nil }
        return value
    }
}

// Form sections for a product: name, photo, category, serving, and nutrition.
struct ProductFields: View {
    @Binding var draft: ProductDraft
    @State private var isShowingNutrition: Bool
    @ScaledMetric(relativeTo: .body) private var servingWidth = 80
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls

    init(draft: Binding<ProductDraft>) {
        _draft = draft
        // Start expanded when editing a product that already has values.
        _isShowingNutrition = State(initialValue: draft.wrappedValue.hasServingOrNutrition)
    }

    var body: some View {
        Section {
            TextField("Item name, e.g. Protein Granola", text: $draft.name)
                .textInputAutocapitalization(.words)
            Picker("Category", selection: $draft.category) {
                ForEach(GroceryCategory.allCases) { category in
                    Text(category.displayName).tag(category)
                }
            }
            ProductPhotoPicker(photoData: $draft.photoData)
        } header: {
            Text("Item")
        } footer: {
            Text("The name, photo, and details are saved, so buying it again reuses them.")
        }

        Section {
            DisclosureGroup(mode.showsNutrition ? "Serving & Nutrition" : "Serving Size", isExpanded: $isShowingNutrition) {
                FormRowLayout {
                    Text("Serving size")
                } value: {
                    TextField("Optional", text: $draft.servingSizeText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: servingWidth)
                        .accessibilityLabel("Serving size")
                    Picker("Serving unit", selection: $draft.servingUnit) {
                        ForEach(MeasureUnit.labelUnits) { unit in
                            Text(unit.label(for: 2)).tag(unit)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                NumberField(title: "Servings per package", text: $draft.servingsPerPackageText)
                // Hidden in Casual Mode, but still held in the draft and saved untouched.
                if mode.showsNutrition {
                    NumberField(title: "Calories", text: $draft.caloriesText, suffix: "kcal")
                    NumberField(title: "Carbohydrates", text: $draft.carbsText, suffix: "g")
                    NumberField(title: "Protein", text: $draft.proteinText, suffix: "g")
                    NumberField(title: "Fat", text: $draft.fatText, suffix: "g")
                }
            }
        } footer: {
            if !mode.showsNutrition {
                Text("Optional. The serving size lets Pantry Ping convert between servings and grams.")
            } else if let source = draft.nutritionSource, source != .entered {
                Text("From \(source.displayName). Databases can be wrong or out of date — check the numbers against your package. Editing any number marks it as entered by you.")
            } else {
                Text("All optional, per serving, from the label. The serving size lets Pantry Ping convert between servings and grams. Blanks show as “not entered”, never as zero.")
            }
        }
    }
}
