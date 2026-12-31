//
//  ContentView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// The root of the app: the tabs (Log only in Fitness Mode), plus the app-wide "now" clock,
// saving, and reminder scheduling. Settings and Saved Products open from the Kitchen's toolbar.
struct ContentView: View {
    // @State lets this view own a value; changing it redraws everything that reads it.
    @State private var now = Date.now

    // @Environment reads values the system provides — here, whether the app is on screen.
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    // The system's, except in tests.
    @Environment(\.reminderCenter) private var reminderCenter
    // Missing only in previews.
    @Environment(SampleKitchen.self) private var sampleKitchen: SampleKitchen?

    @AppStorage("remindersEnabled") private var remindersEnabled = true
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls
    // True when the saved database couldn't be opened this launch (see DatabaseLoader).
    @State private var isShowingDatabaseProblem: Bool
    @State private var isConfirmingFreshStart = false
    @State private var freshStartResult: (title: String, message: String)?
    // False until the welcome flow (name + who it's for) has been completed once.
    @AppStorage(ProfileKeys.hasCompletedOnboarding) private var hasCompletedOnboarding = false

    // `announcesDatabaseProblem` is false after a visit to the sample kitchen: the problem was
    // already explained this launch, and the notice above the tabs stays.
    init(announcesDatabaseProblem: Bool = true) {
        _isShowingDatabaseProblem = State(initialValue: announcesDatabaseProblem && DatabaseLoader.failedStoreURL != nil)
    }

    // Active groceries and meals with a date — the only ones reminders care about.
    // Finished or thrown-away items drop out of these queries, which stops their reminders.
    @Query(filter: #Predicate<GroceryItem> { $0.statusRaw == "active" && $0.expirationDate != nil })
    private var datedGroceries: [GroceryItem]
    @Query(filter: #Predicate<PreparedMeal> { $0.statusRaw == "active" && $0.expirationDate != nil })
    private var datedMeals: [PreparedMeal]

    // True while changes are waiting because a save failed.
    @State private var hasUnsavedFailure = false
    // Mirrors `ChangeSaver.recoveries`, so that a change in it reschedules reminders.
    @State private var saveRecoveries = ChangeSaver.shared.recoveries

    // Plain copies of what reminders need. When any name, date, or date source changes,
    // this array changes, and the `.task(id:)` below reschedules everything.
    private var reminderItems: [ReminderItem] {
        ExpirationReminders.items(from: datedGroceries, meals: datedMeals)
    }

    var body: some View {
        VStack(spacing: 0) {
            // The alert below is easy to dismiss and forget, so this stays while nothing is kept.
            // It sits above the tabs rather than over them, where it would cover the toolbar.
            if let sampleKitchen, sampleKitchen.isOpen {
                AdaptiveStack {
                    Label("Sample kitchen: food changes aren't saved.", systemImage: "info.circle.fill")
                    Button { sampleKitchen.exit() } label: {
                        // 44 points: the smallest size that's easy to tap.
                        Text("Exit").fontWeight(.semibold)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Exit Sample Kitchen")
                }
                .noticeStyle()
            } else if DatabaseLoader.failedStoreURL != nil {
                Label("Temporary kitchen: changes won't be saved.", systemImage: "exclamationmark.triangle.fill")
                    .padding(.vertical, 8)
                    .noticeStyle()
            } else if hasUnsavedFailure {
                // The alert can be answered "Not Now"; this stays until a save works.
                Label("Changes not saved. Free up space and keep Pantry Ping open.", systemImage: "exclamationmark.triangle.fill")
                    .padding(.vertical, 8)
                    .noticeStyle()
            }
            tabs
        }
        .environment(\.now, now)
        // A full-screen cover can't be swiped away, so onboarding is finished before use.
        .fullScreenCover(isPresented: Binding(
            get: { !hasCompletedOnboarding },
            set: { _ in }
        )) {
            OnboardingView()
        }
        .alert("Saved Data Couldn't Be Opened", isPresented: $isShowingDatabaseProblem) {
            Button("Keep My Data", role: .cancel) {}
            if DatabaseLoader.problem.offersFreshStart {
                Button("Start Fresh…", role: .destructive) { isConfirmingFreshStart = true }
            }
        } message: {
            Text(DatabaseLoader.problem.message)
        }
        .alert("Start Fresh?", isPresented: $isConfirmingFreshStart) {
            Button("Cancel", role: .cancel) {}
            Button("Start Fresh", role: .destructive) {
                startFresh()
            }
        } message: {
            Text("Your current saved data will be set aside in a backup file, not deleted.")
        }
        .alert(freshStartResult?.title ?? "", isPresented: Binding(
            get: { freshStartResult != nil },
            set: { if !$0 { freshStartResult = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(freshStartResult?.message ?? "")
        }
        // Refresh "now" whenever the app comes back to the foreground...
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                now = .now
                ChangeSaver.shared.retryAfterReturning(modelContext)
            } else {
                // Saving as the app leaves the screen means nothing waits for the next
                // automatic save if iOS closes it in the background.
                ChangeSaver.shared.save(modelContext)
            }
            noteSaveResult()
        }
        // Saves changes from every screen within about a second, and says so if that fails.
        .task {
            while !Task.isCancelled {
                saveChanges()
                // Nothing in the sample kitchen is kept, so there's nothing to warn about.
                if !isSampleKitchen { ChangeSaver.shared.showAlertIfNeeded(for: modelContext) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // ...and at midnight or after a time-zone change while it stays open.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = .now
        }
        // `.task(id:)` runs this async work on appear and again whenever the id changes
        // (groceries edited, reminders toggled, a new day, or a save that works after one failed)
        // — cancelling any older run.
        .task(id: ReminderSchedule(items: reminderItems, enabled: remindersEnabled, now: now,
                                   onboarded: hasCompletedOnboarding, saveRecoveries: saveRecoveries)) {
            await updateReminders()
        }
    }

    private var tabs: some View {
        // `Tab` is the iOS 18 way to declare tab bar items.
        TabView {
            Tab("Kitchen", systemImage: "refrigerator") {
                HomeView()
            }
            Tab("Meals", systemImage: "takeoutbag.and.cup.and.straw") {
                MealsView()
            }
            // The Food Log is a Fitness Mode tool; in Casual Mode it's out of the way.
            // Nothing is deleted — switching back shows it again.
            if mode == .fitness {
                Tab("Log", systemImage: "fork.knife") {
                    FoodLogView()
                }
            }
            Tab("Shopping", systemImage: "cart") {
                ShoppingListView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath") {
                HistoryView()
            }
        }
    }

    private func startFresh() {
        do {
            let backup = try DatabaseLoader.moveAsideForFreshStart()
            // The user chose to leave the old food behind, so its reminders go too.
            Task { await ExpirationReminders.reschedule(for: [], enabled: false) }
            freshStartResult = ("Reopen Pantry Ping", "Your old data was kept in a backup file (\(backup)). To start with an empty kitchen, swipe Pantry Ping away in the App Switcher, then open it again.")
        } catch DatabaseLoader.FreshStartError.partlyMoved {
            freshStartResult = ("Couldn't Start Fresh", "Only part of your saved data could be set aside. Nothing was deleted. Don't delete Pantry Ping: an app update may be able to recover it.")
        } catch {
            freshStartResult = ("Couldn't Start Fresh", "Your saved data couldn't be set aside, so nothing was changed. Free up some storage, swipe Pantry Ping away in the App Switcher, then open it and try again.")
        }
    }

    private var isSampleKitchen: Bool { sampleKitchen?.isOpen == true }

    private func saveChanges() {
        ChangeSaver.shared.saveAutomatically(modelContext)
        noteSaveResult()
    }

    private func noteSaveResult() {
        hasUnsavedFailure = ChangeSaver.shared.hasUnsavedFailure
        saveRecoveries = ChangeSaver.shared.recoveries
    }

    // The food reminders are about: always the real kitchen's, even while the samples are showing.
    // nil when the saved database couldn't be opened, or opened but couldn't be read.
    private func savedReminderItems() -> [ReminderItem]? {
        guard DatabaseLoader.failedStoreURL == nil else { return nil }
        return try? ExpirationReminders.savedItems(in: sampleKitchen?.realContainer ?? modelContext.container)
    }

    private func updateReminders() async {
        // The change that led here may not be saved yet, and only saved food gets reminders.
        saveChanges()
        // Ask for permission the first time there's actually something to remind about,
        // so the system prompt appears in context rather than at first launch.
        // Never while the welcome screens or the samples are showing.
        if !isSampleKitchen && DatabaseLoader.failedStoreURL == nil && remindersEnabled && hasCompletedOnboarding
            && !reminderItems.isEmpty {
            _ = await ExpirationReminders.requestAuthorizationIfNeeded(center: reminderCenter)
        }
        // Read after the question, which can stay on screen for a while.
        let items = savedReminderItems()
        await ExpirationReminders.refresh(for: items ?? [], enabled: remindersEnabled, databaseIsReadable: items != nil,
                                          center: reminderCenter)
    }
}

private extension View {
    // The strip above the tabs.
    func noticeStyle() -> some View {
        font(.footnote.weight(.medium))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .background(.yellow.opacity(0.3))
    }
}

// Everything that should trigger a reschedule, bundled so `.task(id:)` can compare it.
// `Equatable` lets SwiftUI tell whether it changed.
private struct ReminderSchedule: Equatable {
    let items: [ReminderItem]
    let enabled: Bool
    let now: Date
    let onboarded: Bool
    let saveRecoveries: Int
}

#Preview {
    ContentView()
        .modelContainer(SampleData.previewContainer)
}
