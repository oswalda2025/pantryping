//
//  ShoppingListView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Things you plan to buy. Tapping "Buy" opens the purchase form; once the package is
// saved, the item leaves the list in the same save.
struct ShoppingListView: View {
    @Query(sort: \ShoppingItem.dateAdded) private var items: [ShoppingItem]
    @Query(sort: \Product.name) private var products: [Product]
    @Environment(\.modelContext) private var modelContext

    @State private var newItemName = ""
    @FocusState private var isTyping: Bool
    @State private var purchase: PlannedPurchase?

    // What the purchase sheet needs, copied when Buy is tapped. Saving deletes the entry while
    // the sheet is still closing, and reading a deleted SwiftData model can crash.
    private struct PlannedPurchase: Identifiable {
        let id = UUID()
        let entry: ShoppingItem
        let name: String
        let product: Product?
    }

    private var trimmedName: String {
        newItemName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Add an item", text: $newItemName)
                            .textInputAutocapitalization(.words)
                            .focused($isTyping)
                            .submitLabel(.done)
                            .onSubmit(addItem)
                        Button("Add", action: addItem)
                            .disabled(trimmedName.isEmpty)
                    }
                } footer: {
                    Text("Items matching a saved product reuse its details when you buy them.")
                }

                if !items.isEmpty {
                    Section("To Buy") {
                        ForEach(items) { item in
                            HStack(spacing: 12) {
                                if let product = item.product {
                                    ProductThumbnail(data: product.photoData, size: 36)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                    if item.product != nil {
                                        Text("Saved product")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("Buy") {
                                    // Otherwise the keyboard returns after buying and covers the tabs.
                                    isTyping = false
                                    purchase = PlannedPurchase(entry: item, name: item.name, product: item.product)
                                }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("Buy \(item.name)")
                            }
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    withAnimation { modelContext.delete(item) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Shopping List")
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView(
                        "Your list is empty",
                        systemImage: "cart",
                        description: Text("Add things you plan to buy, or use “Add to Shopping List” on any item.")
                    )
                    .offset(y: 60)
                }
            }
            .sheet(item: $purchase) { planned in
                NavigationStack {
                    if let product = planned.product {
                        BuyAgainView(product: product, showsCancel: true, shoppingEntry: planned.entry) { _ in purchase = nil }
                    } else {
                        NewGroceryView(prefillName: planned.name, showsCancel: true, shoppingEntry: planned.entry) { _ in purchase = nil }
                    }
                }
            }
        }
    }

    private func addItem() {
        guard !trimmedName.isEmpty else { return }
        // Link to a saved product with the same name, so buying reuses its details.
        let match = products.first { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
        withAnimation {
            modelContext.insert(ShoppingItem(name: match?.name ?? trimmedName, product: match))
        }
        newItemName = ""
    }
}
