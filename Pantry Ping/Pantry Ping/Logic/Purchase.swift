//
//  Purchase.swift
//  Pantry Ping
//

import Foundation
import SwiftData

// Recording a purchase. Everything it changes is saved together, so an interruption can't
// leave something both bought and still on the shopping list.
@MainActor
enum Purchase {
    // `product` is only for one that isn't saved yet. `entry` is the shopping-list line this
    // purchase came from, if any.
    static func record(_ packages: [GroceryItem], newProduct product: Product? = nil,
                       fulfilling entry: ShoppingItem? = nil,
                       in context: ModelContext, saver: ChangeSaver? = nil) {
        if let product { context.insert(product) }
        packages.forEach(context.insert)
        if let entry, !entry.isDeleted, entry.modelContext != nil { context.delete(entry) }
        (saver ?? .shared).save(context)
    }
}
