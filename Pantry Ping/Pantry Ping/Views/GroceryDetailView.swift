//
//  GroceryDetailView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// What the "undo this use" question says. A package can't hold more than its size, so if that
// was corrected since, less than the full amount (or nothing) goes back — and it says so.
struct UndoUseQuestion {
    let title: String
    let message: String

    // `returning` is how much really goes back.
    init(_ usage: UsageEntry, in item: GroceryItem, returning milli: Int) {
        let isMealPrep = usage.reason == .mealPrep
        let ending = isMealPrep ? "The meal it was used in keeps its ingredient list." : "The entry is removed."
        // A few thousandths less is only rounding, and would read as "Only 90.7 g of the 90.7 g".
        if milli >= usage.amountMilli || (milli > 0 && usage.amountMilli - milli <= 5) {
            title = "Put \(usage.amountText) back?"
            message = isMealPrep ? "The amount goes back into this item. \(ending)"
                                 : "The amount goes back into this item and the entry is removed."
        } else if milli > 0 {
            title = "Put \(item.amountText(milli: milli)) back?"
            message = "Only \(item.amountText(milli: milli)) of the \(usage.amountText) goes back, because the package size is \(item.startingText). \(ending)"
        } else {
            title = "Remove this use?"
            message = usage.unit == item.quantityUnit
                ? "Nothing goes back, because this item already has all its package size allows (\(item.startingText)). \(ending)"
                : "Nothing goes back, because this item is now measured in a different unit. \(ending)"
        }
    }
}

// Everything about one purchased package, plus the actions that change it:
// Use Some, Correct Amount, Used Up, Thrown Away, food-state changes, Buy Again, edit, and delete.
struct GroceryDetailView: View {
    // SwiftData models are observable: when a property of `item` changes,
    // this view redraws automatically — no @State needed.
    let item: GroceryItem
    // Called after Used Up or Thrown Away, so the Kitchen can offer an Undo banner.
    var onResolved: ((ResolvedNotice) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.now) private var now
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls

    @State private var sheet: DetailSheet?
    @State private var isConfirmingDelete = false
    // Deleting waits until this screen has closed, so it never shows a deleted item.
    @State private var deleteWhenClosed = false
    @State private var shoppingListMessage: String?
    // A use-up the user asked to undo, waiting for confirmation.
    @State private var usageToUndo: UsageEntry?
    // Waiting for the "Did you eat the rest?" answer (Fitness Mode).
    @State private var itemToFinish: GroceryItem?

    // Every sheet this screen can show. One enum means two sheets can't collide.
    private enum DetailSheet: Identifiable {
        case editPackage, editProduct, useSome, correctAmount, buyAgain, updateDate
        case stateChange(FoodState)

        var id: String {
            switch self {
            case .stateChange(let state): "state-\(state.rawValue)"
            default: "\(self)"
            }
        }
    }

    var body: some View {
        // The item may have been deleted elsewhere (e.g. from another tab) while this
        // screen was still open. Reading a deleted SwiftData model can crash, so check first.
        if item.isDeleted || item.modelContext == nil {
            ContentUnavailableView("Item deleted", systemImage: "trash")
        } else {
            details
        }
    }

    @ViewBuilder
    private var details: some View {
        let status = item.expirationStatus(now: now)

        List {
            headerSection(status: status)

            if item.status == .active {
                actionsSection
                foodStateSection
            } else {
                resolvedSection
            }

            productSection
            detailsSection
            historySection

            Section {
                Button("Delete Item", role: .destructive) {
                    isConfirmingDelete = true
                }
            } footer: {
                Text("Deleting removes it completely. To keep your history, use Used Up or Thrown Away instead.")
            }
        }
        .navigationTitle(item.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { sheet = .editPackage }
        }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
        }
        .usedUpQuestion(for: $itemToFinish) { notice in
            onResolved?(notice)
            dismiss()
        }
        .confirmationDialog("Delete \(item.displayName)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                deleteWhenClosed = true
                dismiss()
            }
        } message: {
            if (item.usageEntries ?? []).contains(where: { $0.mealIngredient != nil }) {
                Text("Meals made with it keep their ingredient list, but those amounts can no longer be corrected.")
            }
        }
        .onDisappear {
            if deleteWhenClosed {
                item.delete(in: modelContext)
            }
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: DetailSheet) -> some View {
        switch sheet {
        case .editPackage:
            EditPackageView(item: item)
        case .editProduct:
            if let product = item.product {
                EditProductView(product: product)
            }
        case .useSome:
            UseSomeSheet(package: item)
        case .correctAmount:
            CorrectAmountSheet(item: item)
        case .buyAgain:
            NavigationStack {
                if let product = item.product {
                    BuyAgainView(product: product, showsCancel: true) { _ in self.sheet = nil }
                }
            }
        case .updateDate:
            UseByDateSheet(item: item, newState: nil)
        case .stateChange(let state):
            UseByDateSheet(item: item, newState: state)
        }
    }

    // MARK: - Sections

    private func headerSection(status: ExpirationStatus) -> some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                if item.product?.photoData != nil {
                    ProductThumbnail(data: item.product?.photoData, size: 64)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(item.freshnessText(now: now)).foregroundStyle(status.textColor)
                    } icon: {
                        Image(systemName: status.systemImage).foregroundStyle(status.tint)
                    }
                    .font(.title3.weight(.semibold))
                    Text(summaryLine)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            if item.hasMeaningfulAmount {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(item.remainingText) left")
                        .font(.headline)
                    ProgressView(value: Double(item.remainingAmountMilli), total: Double(max(item.startingAmountMilli, 1)))
                        .accessibilityHidden(true)
                    Text("of \(item.startingText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }

            if item.expirationSource == .suggested, item.expirationDate != nil {
                HStack(alignment: .top) {
                    SuggestedTag()
                    Text(StorageGuidance.caveat)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if item.status == .active && (status == .expired || item.shouldSuggestUseByDate) {
                VStack(alignment: .leading, spacing: 8) {
                    if status == .expired {
                        Text(item.pastDateGuidance)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Button(status != .expired ? "Add a Use-By Date"
                           : item.isPastDateRisky ? "Update Date" : "Still Have It — Update Date") {
                        sheet = .updateDate
                    }
                }
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Button("Use Some", systemImage: "minus.circle") {
                sheet = .useSome
            }
            Button("Correct Amount", systemImage: "slider.horizontal.3") {
                sheet = .correctAmount
            }
            Button("Used Up", systemImage: "checkmark.circle") {
                if UsedUpFlow.asksAboutTheRest(item, mode: mode) {
                    itemToFinish = item
                } else {
                    item.finish()
                    onResolved?(ResolvedNotice(item: item))
                    dismiss()
                }
            }
            .tint(.green)
            Button("Thrown Away", systemImage: "trash") {
                item.throwAway()
                onResolved?(ResolvedNotice(item: item))
                dismiss()
            }
            .tint(.red)
        } footer: {
            Text("Use Some records food you ate or cooked with. Correct Amount fixes Pantry Ping's number without logging anything. Used-up and thrown-away items leave your kitchen and stop reminders, but stay in History.")
        }
    }

    private var foodStateSection: some View {
        Section {
            // One button per state this food can move to next, e.g. Freeze or Thaw.
            ForEach(item.foodState.nextStates) { state in
                Button(state.actionName, systemImage: state.systemImage) {
                    sheet = .stateChange(state)
                }
            }
        } header: {
            Text("Food State: \(item.foodState.displayName)")
        }
    }

    private var resolvedSection: some View {
        Section {
            if let resolved = item.dateResolved {
                LabeledContent(item.status.displayName, value: resolved.formatted(date: .abbreviated, time: .omitted))
            }
            if item.canRestoreToKitchen {
                Button("Move Back to Kitchen", systemImage: "arrow.uturn.backward") {
                    item.restoreToKitchen()
                }
            } else if item.remainingAmountMilli == 0 {
                Text("All of it was used, so there's nothing to move back. To put an amount back, swipe left on a use in History below.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var productSection: some View {
        Section {
            if let product = item.product {
                if let serving = product.servingDescription {
                    LabeledContent("Serving", value: serving)
                }
                if mode.showsNutrition && !product.nutrition.isEmpty {
                    LabeledContent("Calories", value: NutritionFormat.calories(product.calories))
                    LabeledContent("Carbohydrates", value: NutritionFormat.grams(product.carbs))
                    LabeledContent("Protein", value: NutritionFormat.grams(product.protein))
                    LabeledContent("Fat", value: NutritionFormat.grams(product.fat))
                }
                Button("Edit Saved Product", systemImage: "pencil") { sheet = .editProduct }
            }
            Button("Buy Again", systemImage: "arrow.clockwise") {
                // Make sure a product exists before the sheet appears (older items may lack one).
                _ = ensureProduct()
                sheet = .buyAgain
            }
            Button("Add to Shopping List", systemImage: "cart.badge.plus", action: addToShoppingList)
            if let shoppingListMessage {
                Text(shoppingListMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(mode.showsNutrition && item.product?.nutrition.isEmpty == false ? "Saved Product · per serving" : "Saved Product")
        } footer: {
            if mode.showsNutrition, let source = item.product?.nutritionSource, source != .entered {
                Text("Nutrition from \(source.displayName) — check against your package.")
            }
        }
    }

    private var detailsSection: some View {
        Section("Details") {
            if item.hasMeaningfulAmount {
                LabeledContent("Package size", value: item.startingText)
            }
            if let price = item.price {
                LabeledContent("Price", value: Money.text(price))
            }
            if let date = item.expirationDate {
                LabeledContent {
                    HStack {
                        if item.expirationSource == .suggested { SuggestedTag() }
                        Text(date.formatted(date: .abbreviated, time: .omitted))
                    }
                } label: {
                    Text("Use by")
                }
            } else {
                LabeledContent("Use by", value: "No date")
            }
            if item.originalExpirationDate != item.expirationDate {
                dateRow("Original date", item.originalExpirationDate, fallback: "None")
            }
            if let bought = item.knownPurchaseDate {
                dateRow("Purchased", bought)
            } else {
                LabeledContent("Purchased", value: "Not entered")
                dateRow("Added", item.dateAdded)
            }
            dateRow("Opened", item.dateOpened)
            dateRow("Cooked", item.dateCooked)
            dateRow("Frozen", item.dateFrozen)
            dateRow("Thawed", item.dateThawed)
            if !item.notes.isEmpty {
                LabeledContent("Notes", value: item.notes)
            }
        }
    }

    // Events (bought, frozen, moved...) and usage merged into one timeline, newest first.
    private var historySection: some View {
        Section {
            ForEach(timeline) { entry in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: entry.systemImage)
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                        if !entry.detail.isEmpty {
                            Text(entry.detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                // Any use-up (eaten, meal prep, or other) can be undone here to fix mistakes.
                .swipeActions {
                    if let usage = entry.usage {
                        Button("Undo", systemImage: "arrow.uturn.backward") { usageToUndo = usage }
                            .tint(.orange)
                    }
                }
            }
        } header: {
            Text("History")
        } footer: {
            if item.usageEntries?.isEmpty == false {
                Text("Swipe left on a use to undo it and put the amount back.")
            }
        }
        .confirmationDialog(
            usageToUndo.map { undoQuestion($0).title } ?? "",
            isPresented: Binding(get: { usageToUndo != nil }, set: { if !$0 { usageToUndo = nil } }),
            titleVisibility: .visible,
            presenting: usageToUndo
        ) { usage in
            Button("Undo This Use", role: .destructive) {
                withAnimation { usage.undo(in: modelContext) }
            }
        } message: { usage in
            Text(undoQuestion(usage).message)
        }
    }

    // The one place that says how much an undo puts back.
    private func undoQuestion(_ usage: UsageEntry) -> UndoUseQuestion {
        UndoUseQuestion(usage, in: item, returning: item.undoReturnMilli(for: usage))
    }

    private struct TimelineEntry: Identifiable {
        // A stable identity (the database ID), so rows don't redraw as new ones every time.
        let id: PersistentIdentifier
        let date: Date
        let systemImage: String
        let title: String
        let detail: String
        var usage: UsageEntry?
    }

    private var timeline: [TimelineEntry] {
        let events = (item.events ?? []).map { event in
            let kind = FoodEventKind(rawValue: event.kindRaw) ?? .note
            return TimelineEntry(id: event.persistentModelID, date: event.date, systemImage: kind.systemImage,
                                 title: kind.title, detail: event.detail)
        }
        let uses = (item.usageEntries ?? []).map { entry in
            TimelineEntry(id: entry.persistentModelID, date: entry.date, systemImage: entry.reason.systemImage,
                          title: "\(entry.reason.displayName): \(entry.isEstimate ? "about " : "")\(entry.amountText)",
                          detail: entry.isEstimate ? "Estimate" : "", usage: entry)
        }
        return (events + uses).sorted { $0.date > $1.date }
    }

    // "Pantry · Dry & Canned Goods"
    private var summaryLine: String {
        var parts = [item.storageLocation.displayName, item.category.displayName]
        if item.foodState != .fresh {
            parts.insert(item.foodState.displayName, at: 1)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func dateRow(_ title: String, _ date: Date?, fallback: String? = nil) -> some View {
        if let date {
            LabeledContent(title, value: date.formatted(date: .abbreviated, time: .omitted))
        } else if let fallback {
            LabeledContent(title, value: fallback)
        }
    }

    // MARK: - Actions

    // Older items may not have a saved product yet; create one so Buy Again works.
    private func ensureProduct() -> Product {
        if let product = item.product { return product }
        let product = Product(name: item.name, category: item.category)
        modelContext.insert(product)
        item.product = product
        return product
    }

    private func addToShoppingList() {
        shoppingListMessage = ShoppingList.add(ensureProduct(), in: modelContext)
    }
}

#Preview {
    NavigationStack {
        GroceryDetailView(item: SampleData.previewSampleItem)
    }
    .modelContainer(SampleData.previewContainer)
}
