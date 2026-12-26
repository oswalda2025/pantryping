//
//  UsedUpFlow.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// What just left the kitchen, so an Undo banner can bring it back after a mis-tap.
struct ResolvedNotice: Identifiable {
    let id = UUID()
    let item: GroceryItem
    let message: String
    // Set when the rest was logged as eaten: undoing removes that entry instead.
    var loggedRest: UsageEntry?

    init(item: GroceryItem, loggedRest: UsageEntry? = nil) {
        self.item = item
        self.loggedRest = loggedRest
        message = "\(item.displayName): \(item.status.displayName)"
    }

    func undo(in context: ModelContext) {
        // It may have been undone in the Food Log, or deleted, while the banner was showing.
        func isGone(_ model: any PersistentModel) -> Bool { model.isDeleted || model.modelContext == nil }
        guard !isGone(item) else { return }
        if let loggedRest {
            if !isGone(loggedRest) { loggedRest.undo(in: context) }
        } else {
            item.undoResolve(in: context)
        }
    }
}

enum UsedUpFlow {
    // Marking something Used Up while Pantry Ping still shows some left: in Fitness Mode the
    // user is asked whether the rest was eaten, so the Food Log isn't short. Casual Mode
    // has no Food Log, so it just marks it.
    static func asksAboutTheRest(_ item: GroceryItem, mode: AppMode) -> Bool {
        guard mode == .fitness, item.remainingAmountMilli > 0 else { return false }
        // A plain "1 piece" is only worth a question when it has something to add to the log.
        return item.hasMeaningfulAmount || !item.nutrition(forMilli: item.remainingAmountMilli).isEmpty
    }

    static func asksAboutTheRest(_ meal: PreparedMeal, mode: AppMode) -> Bool {
        mode == .fitness && meal.remainingAmountMilli > 0
    }

    // Taking everything that's left also marks it Used Up. nil when that has already happened,
    // e.g. a second tap while the question is closing, so nothing is logged twice.
    static func logTheRest(of item: GroceryItem) -> UsageEntry? {
        try? item.use(item.remainingAmountMilli, reason: .ate)
    }

    static func logTheRest(of meal: PreparedMeal) -> UsageEntry? {
        try? meal.eat(meal.remainingAmountMilli)
    }

    // Used Up without logging anything. The amount left stays on record.
    static func finish(_ item: GroceryItem) {
        guard item.status == .active else { return }
        item.finish()
    }

    static func finish(_ meal: PreparedMeal) {
        guard meal.status == .active else { return }
        meal.status = .used
    }
}

private struct UsedUpQuestion<Food>: ViewModifier {
    @Binding var food: Food?
    let remainingText: (Food) -> String
    // True when the rest was eaten.
    let onAnswer: (Food, Bool) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Did you eat the rest?",
            isPresented: Binding(get: { food != nil }, set: { if !$0 { food = nil } }),
            titleVisibility: .visible,
            presenting: food
        ) { food in
            Button("Yes, Log \(remainingText(food)) as Eaten") { onAnswer(food, true) }
            Button("No, Just Mark Used Up") { onAnswer(food, false) }
            Button("Cancel", role: .cancel) {}
        } message: { food in
            Text("Pantry Ping still shows \(remainingText(food)) left.")
        }
    }
}

// A small banner at the bottom with an Undo button. It goes away by itself after a few seconds.
private struct UndoBanner: ViewModifier {
    @Binding var notice: ResolvedNotice?
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let notice {
                HStack(spacing: 12) {
                    Text(notice.message)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Undo") {
                        withAnimation {
                            notice.undo(in: modelContext)
                            self.notice = nil
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                .padding(.horizontal)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                // `.task(id:)` restarts the timer for each new notice. SwiftUI also cancels it when
                // the screen changes (e.g. popping back from an item); a cancelled timer must
                // not hide the banner, so only a sleep that ran its full time does.
                .task(id: notice.id) {
                    guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
                    withAnimation { self.notice = nil }
                }
            }
        }
    }
}

extension View {
    // Presents the "Did you eat the rest?" question while `item` is set.
    func usedUpQuestion(for item: Binding<GroceryItem?>, onDone: @escaping (ResolvedNotice) -> Void) -> some View {
        modifier(UsedUpQuestion(food: item, remainingText: \.remainingText) { item, ateTheRest in
            guard item.status == .active else { return }
            let entry = ateTheRest ? UsedUpFlow.logTheRest(of: item) : nil
            if entry == nil { UsedUpFlow.finish(item) }
            onDone(ResolvedNotice(item: item, loggedRest: entry))
        })
    }

    // The same question for a prepared meal.
    func usedUpQuestion(for meal: Binding<PreparedMeal?>, onDone: @escaping () -> Void) -> some View {
        modifier(UsedUpQuestion(food: meal, remainingText: \.remainingText) { meal, ateTheRest in
            guard meal.status == .active else { return }
            if !ateTheRest || UsedUpFlow.logTheRest(of: meal) == nil { UsedUpFlow.finish(meal) }
            onDone()
        })
    }

    func undoBanner(_ notice: Binding<ResolvedNotice?>) -> some View {
        modifier(UndoBanner(notice: notice))
    }
}
