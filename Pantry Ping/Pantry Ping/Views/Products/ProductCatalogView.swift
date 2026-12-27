//
//  ProductCatalogView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Every product you've saved, for buying again or adding to the shopping list.
struct ProductCatalogView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Product.name) private var products: [Product]
    @State private var searchText = ""
    @State private var productToBuy: Product?

    private var matchingProducts: [Product] {
        guard !searchText.isEmpty else { return products }
        return products.filter { $0.name.localizedStandardContains(searchText) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(matchingProducts) { product in
                    NavigationLink {
                        ProductDetailView(product: product)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ProductSummaryRow(product: product)
                            let count = product.activePackages.count
                            if count > 0 {
                                Text("\(count) in your kitchen")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 60)
                            }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Buy Again", systemImage: "arrow.clockwise") { productToBuy = product }
                            .tint(.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Add to List", systemImage: "cart.badge.plus") {
                            ShoppingList.add(product, in: modelContext)
                        }
                        .tint(.orange)
                    }
                }
            }
            .navigationTitle("Saved Products")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search products")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .overlay {
                if products.isEmpty {
                    ContentUnavailableView(
                        "No saved products yet",
                        systemImage: "square.grid.2x2",
                        description: Text("Products are saved the first time you add an item, so buying again is quick.")
                    )
                }
            }
            .sheet(item: $productToBuy) { product in
                NavigationStack {
                    BuyAgainView(product: product, showsCancel: true) { _ in productToBuy = nil }
                }
            }
        }
    }
}

// One product: photo, serving, nutrition, and every package bought of it.
struct ProductDetailView: View {
    let product: Product
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.now) private var now
    @State private var isBuying = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    // Deleting waits until this screen has closed, so it never shows a deleted product.
    @State private var deleteWhenClosed = false
    @State private var message: String?

    private var pastPackages: [GroceryItem] {
        (product.packages ?? [])
            .filter { $0.status != .active }
            .sorted { $0.purchaseDate > $1.purchaseDate }
    }

    var body: some View {
        if product.isDeleted || product.modelContext == nil {
            ContentUnavailableView("Product deleted", systemImage: "trash")
        } else {
            content
        }
    }

    private var content: some View {
        List {
            Section {
                if let photo = product.photoData {
                    ProductThumbnail(data: photo, size: 160)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                LabeledContent("Category", value: product.category.displayName)
                LabeledContent("Serving", value: product.servingDescription ?? "not entered")
                if let servings = product.servingsPerPackage {
                    LabeledContent("Servings per package", value: Quantity.number(servings, maxFractionDigits: 2))
                }
            }

            if mode.showsNutrition {
                Section {
                    LabeledContent("Calories", value: NutritionFormat.calories(product.calories))
                    LabeledContent("Carbohydrates", value: NutritionFormat.grams(product.carbs))
                    LabeledContent("Protein", value: NutritionFormat.grams(product.protein))
                    LabeledContent("Fat", value: NutritionFormat.grams(product.fat))
                    if let barcode = product.barcode {
                        LabeledContent("Barcode", value: barcode)
                    }
                } header: {
                    Text("Nutrition per serving")
                } footer: {
                    if let source = product.nutritionSource {
                        Text(source == .entered ? "Entered by you." : "From \(source.displayName) — check against your package.")
                    }
                }
            } else if let barcode = product.barcode {
                Section {
                    LabeledContent("Barcode", value: barcode)
                }
            }

            Section {
                Button("Buy Again", systemImage: "arrow.clockwise") { isBuying = true }
                Button("Add to Shopping List", systemImage: "cart.badge.plus") {
                    message = ShoppingList.add(product, in: modelContext)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }

            if !product.activePackagesByExpiry.isEmpty {
                Section("In Your Kitchen") {
                    ForEach(product.activePackagesByExpiry) { package in
                        NavigationLink {
                            GroceryDetailView(item: package)
                        } label: {
                            packageRow(package)
                        }
                    }
                }
            }

            if !pastPackages.isEmpty {
                Section("History") {
                    ForEach(pastPackages) { package in
                        NavigationLink {
                            GroceryDetailView(item: package)
                        } label: {
                            packageRow(package)
                        }
                    }
                }
            }

            Section {
                Button("Delete Product", role: .destructive) { isConfirmingDelete = true }
            } footer: {
                Text("Items you've bought stay in your kitchen and History.")
            }
        }
        .navigationTitle(product.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { isEditing = true }
        }
        .sheet(isPresented: $isBuying) {
            NavigationStack {
                BuyAgainView(product: product, showsCancel: true) { _ in isBuying = false }
            }
        }
        .sheet(isPresented: $isEditing) {
            EditProductView(product: product)
        }
        .onDisappear {
            if deleteWhenClosed {
                // Packages stay; their amounts are first pinned to g/ml so they still make sense.
                product.pinServingPackagesToMeasuredUnits()
                modelContext.delete(product)
            }
        }
        .confirmationDialog("Delete \(product.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                deleteWhenClosed = true
                dismiss()
            }
        } message: {
            Text("Items you've bought stay in your kitchen and History with their amounts, but future uses of them won't have nutrition or serving conversions.")
        }
    }

    private func packageRow(_ package: GroceryItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(package.purchaseLabel)
            Text(package.status == .active
                 ? "\(package.remainingText) left · \(package.freshnessText(now: now))"
                 : package.status.displayName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

// Adding a saved product to the shopping list from several screens goes through one place, so it's
// never listed twice. (Names typed on the Shopping tab are added as they are.)
enum ShoppingList {
    @discardableResult
    static func add(_ product: Product, in context: ModelContext) -> String {
        if !(product.shoppingItems ?? []).isEmpty {
            return "Already on your shopping list."
        }
        context.insert(ShoppingItem(name: product.name, product: product))
        return "Added to your shopping list."
    }
}
