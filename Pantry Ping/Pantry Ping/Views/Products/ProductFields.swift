//
//  ProductFields.swift
//  Pantry Ping
//

import SwiftUI

// The editable details of a saved product while the form is open. Each number is a `NumberEntry`,
// so one that isn't edited is saved back exactly as it was.
// Only the name is required; blank numbers are saved as "not entered" (nil), never 0.
struct ProductDraft {
    var name = ""
    var category = GroceryCategory.other
    var photoData: Data?
    private(set) var servingSizeEntry: NumberEntry<Double>
    var servingUnit = MeasureUnit.gram
    private(set) var servingsPerPackageEntry: NumberEntry<Double>
    private(set) var caloriesEntry: NumberEntry<Double>
    private(set) var carbsEntry: NumberEntry<Double>
    private(set) var proteinEntry: NumberEntry<Double>
    private(set) var fatEntry: NumberEntry<Double>
    var barcode: String?
    // Where the nutrition came from, and the exact numbers it gave. If the user changes
    // any number, the source becomes "entered by you".
    var lookupSource: NutritionDataSource?
    var lookedUpNutrition: NutritionFacts?

    // `locale`: the region the numbers are typed in; nil means the phone's.
    init(name: String = "", locale: Locale? = nil) {
        self.init(servingSize: nil, servingsPerPackage: nil, nutrition: .empty, locale: locale)
        self.name = name
    }

    // Pre-filled from a barcode lookup.
    init(lookup: FoodLookupResult, locale: Locale? = nil) {
        // Working out a serving from "per 100 g" leaves long decimals, so nutrition is rounded
        // to one decimal: what's saved is exactly what the form showed.
        func rounded(_ value: Double?) -> Double? { value.map { ($0 * 10).rounded() / 10 } }
        let shown = NutritionFacts(calories: rounded(lookup.nutrition.calories), carbs: rounded(lookup.nutrition.carbs),
                                   protein: rounded(lookup.nutrition.protein), fat: rounded(lookup.nutrition.fat))
        self.init(servingSize: lookup.servingSize, servingsPerPackage: nil, nutrition: shown, locale: locale)
        name = lookup.name
        barcode = lookup.barcode
        servingUnit = lookup.servingUnit
        lookupSource = lookup.source
        lookedUpNutrition = shown
    }

    init(product: Product, locale: Locale? = nil) {
        self.init(servingSize: product.servingSize, servingsPerPackage: product.servingsPerPackage,
                  nutrition: product.nutrition, locale: locale)
        name = product.name
        category = product.category
        photoData = product.photoData
        servingUnit = product.servingUnit ?? .gram
        barcode = product.barcode
        lookupSource = product.nutritionSource
        lookedUpNutrition = product.nutrition
    }

    private init(servingSize: Double?, servingsPerPackage: Double?, nutrition: NutritionFacts, locale: Locale?) {
        servingSizeEntry = NumberEntry(servingSize, locale: locale)
        servingsPerPackageEntry = NumberEntry(servingsPerPackage, locale: locale)
        caloriesEntry = NumberEntry(nutrition.calories, locale: locale)
        carbsEntry = NumberEntry(nutrition.carbs, locale: locale)
        proteinEntry = NumberEntry(nutrition.protein, locale: locale)
        fatEntry = NumberEntry(nutrition.fat, locale: locale)
    }

    // What the text fields edit.
    var servingSizeText: String { get { servingSizeEntry.text } set { servingSizeEntry.text = newValue } }
    var servingsPerPackageText: String { get { servingsPerPackageEntry.text } set { servingsPerPackageEntry.text = newValue } }
    var caloriesText: String { get { caloriesEntry.text } set { caloriesEntry.text = newValue } }
    var carbsText: String { get { carbsEntry.text } set { carbsEntry.text = newValue } }
    var proteinText: String { get { proteinEntry.text } set { proteinEntry.text = newValue } }
    var fatText: String { get { fatEntry.text } set { fatEntry.text = newValue } }

    var nutritionSource: NutritionDataSource? {
        if nutrition.isEmpty { return nil }
        if let lookupSource, nutrition == lookedUpNutrition { return lookupSource }
        return .entered
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // The serving size as typed so far, for the parts of the form that depend on it.
    var servingSize: Double? { servingSizeEntry.value.flatMap { $0 > 0 ? $0 : nil } }

    // Text that can't be read keeps the saved number. `problem` stops the form from saving that,
    // except where the fields are hidden.
    var nutrition: NutritionFacts {
        NutritionFacts(
            calories: caloriesEntry.valueOrSaved,
            carbs: carbsEntry.valueOrSaved,
            protein: proteinEntry.valueOrSaved,
            fat: fatEntry.valueOrSaved
        )
    }

    var hasServingOrNutrition: Bool {
        !servingSizeText.isEmpty || !servingsPerPackageText.isEmpty || !nutrition.isEmpty
    }

    // A message explaining what's wrong, or nil when the draft can be saved.
    // Casual Mode hides the nutrition fields, so it never complains about them.
    func problem(in mode: AppMode) -> String? {
        if trimmedName.isEmpty { return "Enter a name." }
        if let problem = servingSizeEntry.problem("Serving size", .moreThanZero)
            ?? servingsPerPackageEntry.problem("Servings per package", .moreThanZero) { return problem }
        guard mode.showsNutrition else { return nil }
        return caloriesEntry.problem("Calories", .zeroOrMore)
            ?? carbsEntry.problem("Carbohydrates", .zeroOrMore)
            ?? proteinEntry.problem("Protein", .zeroOrMore)
            ?? fatEntry.problem("Fat", .zeroOrMore)
    }

    func apply(to product: Product) {
        let newSize = servingSizeEntry.valueOrSaved
        let newUnit = newSize == nil ? nil : servingUnit
        // Changing the label serving must not change how much is in packages already bought.
        if product.servingSize != newSize || product.servingUnit != newUnit {
            product.pinServingPackagesToMeasuredUnits()
        }
        product.name = trimmedName
        product.category = category
        product.photoData = photoData
        product.servingSize = newSize
        product.servingUnit = newUnit
        product.servingsPerPackage = servingsPerPackageEntry.valueOrSaved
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
