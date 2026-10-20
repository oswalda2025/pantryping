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
        if let loggedRest {
            loggedRest.undo(in: context)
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
        mode == .fitness && item.hasMeaningfulAmount && item.remainingAmountMilli > 0
    }
}

private struct UsedUpQuestion: ViewModifier {
    @Binding var item: GroceryItem?
    let onDone: (ResolvedNotice) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Did you eat the rest?",
            isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }),
            titleVisibility: .visible,
            presenting: item
        ) { item in
            Button("Yes, Log \(item.remainingText) as Eaten") {
                // Taking everything that's left also marks it Used Up.
                let entry = try? item.use(item.remainingAmountMilli, reason: .ate)
                onDone(ResolvedNotice(item: item, loggedRest: entry))
            }
            Button("No, Just Mark Used Up") {
                item.finish()
                onDone(ResolvedNotice(item: item))
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Pantry Ping still shows \(item.remainingText) left.")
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
        modifier(UsedUpQuestion(item: item, onDone: onDone))
    }

    func undoBanner(_ notice: Binding<ResolvedNotice?>) -> some View {
        modifier(UndoBanner(notice: notice))
    }
}
