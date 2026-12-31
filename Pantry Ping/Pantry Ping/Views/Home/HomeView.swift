//
//  HomeView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// The main screen. Answers one question at a glance: "What should I use next?"
struct HomeView: View {
    // @Query fetches groceries from SwiftData and refreshes automatically when they change.
    // Only items still in the kitchen belong here; used/thrown-away items live in History.
    // (The string literal matches ItemStatus.active.rawValue — #Predicate can't call enum code.)
    @Query(filter: #Predicate<GroceryItem> { $0.statusRaw == "active" })
    private var groceries: [GroceryItem]

    @Environment(\.now) private var now
    // Missing only in previews.
    @Environment(SampleKitchen.self) private var sampleKitchen: SampleKitchen?
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls

    // nil means "All locations".
    @State private var locationFilter: StorageLocation?
    @State private var searchText = ""
    @State private var isShowingAddForm = false
    @State private var isShowingSettings = false
    @State private var isShowingProducts = false
    // Setting one of these to an item presents a sheet for it.
    @State private var itemToRedate: GroceryItem?
    @State private var itemToUse: GroceryItem?
    // Waiting for the "Did you eat the rest?" answer (Fitness Mode).
    @State private var itemToFinish: GroceryItem?
    // What just left the kitchen, for the Undo banner.
    @State private var undoNotice: ResolvedNotice?

    var body: some View {
        // How many packages of each product are in the kitchen. Asking each product instead would
        // read every package of it ever bought from the database, one at a time.
        // Not keyed by the database ID, which changes the first time a product is saved.
        let packageCounts = Dictionary(groceries.compactMap(\.product).map { (ObjectIdentifier($0), 1) },
                                       uniquingKeysWith: +)
        // NavigationStack enables pushing to a detail screen and shows the title bar.
        return NavigationStack {
            List {
                if !groceries.isEmpty {
                    PantrySummary(groceries: groceries, now: now)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))

                    locationPicker
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())

                    // A row, not an overlay: at large text an overlay covers the list and filter.
                    if !groceries.contains(where: matchesFilters) {
                        noMatches
                            .fixedSize(horizontal: false, vertical: true) // wrap, don't cut off
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                ForEach(sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.items) { item in
                            NavigationLink(value: item) {
                                GroceryRow(item: item, hasOtherPackages: item.product.map {
                                    packageCounts[ObjectIdentifier($0), default: 0] > 1
                                } ?? false)
                            }
                            .swipeActions(edge: .leading) {
                                Button("Use Some", systemImage: "minus.circle") {
                                    itemToUse = item
                                }
                                .tint(.blue)
                                Button("Used Up", systemImage: "checkmark") {
                                    resolve(item, as: .used)
                                }
                                .tint(.green)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("Thrown Away", systemImage: "trash") {
                                    resolve(item, as: .discarded)
                                }
                                .tint(.red)
                                if item.expirationStatus(now: now) == .expired {
                                    Button(item.isPastDateRisky ? "Update Date" : "Still Have It",
                                           systemImage: "arrow.uturn.backward") {
                                        itemToRedate = item
                                    }
                                    .tint(.blue)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Pantry Ping")
            .searchable(text: $searchText, prompt: "Search your kitchen")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Saved Products", systemImage: "square.grid.2x2") { isShowingProducts = true }
                }
                // Settings is one obvious tap away. Adding an item is the big button below.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            // Tells the NavigationStack which screen to show for a tapped GroceryItem.
            .navigationDestination(for: GroceryItem.self) { item in
                GroceryDetailView(item: item) { notice in
                    withAnimation { undoNotice = notice }
                }
            }
            .usedUpQuestion(for: $itemToFinish) { notice in
                withAnimation { undoNotice = notice }
            }
            // Under the banner and the Add button, so the message never covers either.
            .overlay {
                emptyState
            }
            // The banner sits above the Add button: it's attached to the list, whose safe
            // area the button's inset below shrinks.
            .undoBanner($undoNotice)
            // The primary action, centered at the bottom. As a safe-area inset (not an
            // overlay) the list can scroll its last row clear of it.
            .safeAreaInset(edge: .bottom) {
                AddItemButton { isShowingAddForm = true }
                    .padding(.bottom, 8)
            }
            .sheet(isPresented: $isShowingAddForm) {
                AddGroceryView()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $isShowingProducts) {
                ProductCatalogView()
            }
            .sheet(item: $itemToUse) { item in
                UseSomeSheet(package: item)
            }
            // `item:` presents the sheet whenever the optional becomes non-nil.
            .sheet(item: $itemToRedate) { item in
                UseByDateSheet(item: item, newState: nil)
            }
            .animation(.default, value: groceries.count)
        }
    }

    // MARK: - Sections

    // The filtered groceries, grouped into urgency sections, most urgent first.
    private var sections: [(title: String, items: [GroceryItem])] {
        let visible = GroceryItem.sortedByUrgency(
            groceries.filter(matchesFilters),
            now: now
        )
        let groups: [(title: String, statuses: [ExpirationStatus])] = [
            ("Past Date", [.expired]),
            ("Needs Attention", [.urgent]),
            ("Use Soon", [.useSoon]),
            ("Your Food", [.fresh, .noDate]),
        ]
        // compactMap transforms each group and drops the nil (empty) ones.
        return groups.compactMap { group in
            let items = visible.filter { group.statuses.contains($0.expirationStatus(now: now)) }
            return items.isEmpty ? nil : (group.title, items)
        }
    }

    private func matchesFilters(_ item: GroceryItem) -> Bool {
        let matchesLocation = locationFilter == nil || item.storageLocation == locationFilter
        let matchesSearch = searchText.isEmpty || item.displayName.localizedStandardContains(searchText)
        return matchesLocation && matchesSearch
    }

    private var locationPicker: some View {
        Picker("Location", selection: $locationFilter) {
            Text("All").tag(StorageLocation?.none)
            ForEach(StorageLocation.allCases) { location in
                Text(location.displayName).tag(Optional(location))
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Empty states

    @ViewBuilder
    private var emptyState: some View {
        if groceries.isEmpty {
            ContentUnavailableView {
                Label("Your kitchen is empty", systemImage: "refrigerator")
            } description: {
                // The big + button below is the way to add; one button, not two.
                Text("Tap + to add what you bought, and Pantry Ping will tell you what to use first.")
            } actions: {
                Button {
                    sampleKitchen?.enter(now: now)
                } label: {
                    // 44 points: the smallest size that's easy to tap.
                    Text("Try Sample Items")
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
            }
        }
    }

    @ViewBuilder
    private var noMatches: some View {
        if searchText.isEmpty {
            ContentUnavailableView(
                "Nothing in the \(locationFilter?.displayName ?? "kitchen")",
                systemImage: "tray",
                description: Text("Items you store here will show up in this list.")
            )
        } else {
            ContentUnavailableView.search(text: searchText)
        }
    }

    // MARK: - Actions

    private func resolve(_ item: GroceryItem, as status: ItemStatus) {
        if status == .used && UsedUpFlow.asksAboutTheRest(item, mode: mode) {
            itemToFinish = item
            return
        }
        withAnimation {
            if status == .used {
                item.finish()
            } else {
                item.throwAway()
            }
            undoNotice = ResolvedNotice(item: item)
        }
    }
}

// The friendly header: greeting plus a one-line pantry status.
private struct PantrySummary: View {
    let groceries: [GroceryItem]
    let now: Date
    @AppStorage(ProfileKeys.name) private var name = ""

    var body: some View {
        let statuses = groceries.map { $0.expirationStatus(now: now) }
        let expiredCount = statuses.filter { $0 == .expired }.count
        let urgentCount = statuses.filter { $0 == .urgent }.count

        VStack(alignment: .leading, spacing: 4) {
            Text(greeting)
                .font(.title3.weight(.semibold))
            Label(summary(expired: expiredCount, urgent: urgentCount),
                  systemImage: expiredCount + urgentCount > 0 ? "bell.badge" : "checkmark.seal")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // "Good evening, Dhiren" — or just "Good evening" when no name was given.
    private var greeting: String {
        let timeOfDay = switch Calendar.current.component(.hour, from: now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? timeOfDay : "\(timeOfDay), \(trimmed)"
    }

    private func summary(expired: Int, urgent: Int) -> String {
        switch (expired, urgent) {
        case (0, 0):
            return "Nothing urgent — \(groceries.count) \(groceries.count == 1 ? "item" : "items") in your kitchen."
        case (0, _):
            return "\(urgent) \(urgent == 1 ? "item needs" : "items need") attention — use today or tomorrow."
        case (_, 0):
            return "\(expired) \(expired == 1 ? "item is" : "items are") past \(expired == 1 ? "its" : "their") date."
        default:
            // Matches the section names below: "Needs Attention" and "Past Date".
            return "\(urgent) \(urgent == 1 ? "needs" : "need") attention · \(expired) past date."
        }
    }
}

#Preview {
    HomeView()
        .modelContainer(SampleData.previewContainer)
}
