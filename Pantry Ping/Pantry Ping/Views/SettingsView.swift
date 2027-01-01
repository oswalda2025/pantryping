//
//  SettingsView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData
import UserNotifications

struct SettingsView: View {
    @AppStorage("remindersEnabled") private var remindersEnabled = true
    @AppStorage(ProfileKeys.name) private var name = ""
    @AppStorage(ProfileKeys.householdType) private var householdRaw = HouseholdType.solo.rawValue
    @State private var usdaKey = USDAKeyStore.shared.read()
    @State private var usdaKeyFailed = false
    @AppStorage(FoodLookup.keyRefusedKey) private var usdaKeyRefused = false
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    // True when the user has turned notifications off for Pantry Ping in iOS Settings.
    @State private var notificationsDenied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $name)
                        .textInputAutocapitalization(.words)
                    Picker("Set up for", selection: $householdRaw) {
                        ForEach(HouseholdType.allCases) { type in
                            Label(type.title, systemImage: type.systemImage).tag(type.rawValue)
                        }
                    }
                } header: {
                    Text("Profile")
                } footer: {
                    Text("Your profile and food are saved on this iPhone. Your iPhone backups may include them.")
                }

                Section {
                    Picker("Mode", selection: $mode) {
                        ForEach(AppMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Mode")
                } footer: {
                    Text("\(mode.subtitle) Switching never deletes or changes your food, meals, or logged nutrition — it only changes what's shown.")
                }

                Section {
                    Toggle("Expiration Reminders", isOn: $remindersEnabled)
                    if remindersEnabled && notificationsDenied,
                       let settingsURL = URL(string: UIApplication.openNotificationSettingsURLString) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Notifications are off for Pantry Ping in iOS Settings.", systemImage: "bell.slash")
                                .foregroundStyle(Color.warningText)
                            Link("Open Settings", destination: settingsURL)
                        }
                        .font(.callout)
                    }
                } footer: {
                    Text("A daily reminder at 9 AM when items or prepared meals have 3, 2, 1, or 0 days left. Used-up and thrown-away items never get reminders.")
                }

                Section {
                    TextField("USDA API key (optional)", text: $usdaKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                        .onChange(of: usdaKey) { _, newKey in
                            usdaKeyFailed = !USDAKeyStore.shared.save(newKey)
                            usdaKeyRefused = false
                        }
                    if usdaKeyFailed {
                        Text("Your key couldn't be saved. Try entering it again.")
                            .font(.callout)
                            .foregroundStyle(Color.dangerText)
                    }
                    if usdaKeyRefused && FoodLookup.personalKey(usdaKey) != nil {
                        Text("USDA didn't accept this key at the last lookup. Check it, or remove it.")
                            .font(.callout)
                            .foregroundStyle(Color.warningText)
                    }
                    if let signUp = URL(string: "https://fdc.nal.usda.gov/api-key-signup") {
                        Link("Get a Free USDA Key", destination: signUp)
                    }
                } header: {
                    Text("Barcode Lookup")
                } footer: {
                    Text(FoodLookup.personalKey(usdaKey) == nil
                         ? "Scanning uses Open Food Facts, a free worldwide database. Optionally, add your own free USDA key to check official US label data first. Lookups send the barcode, not your name or food list."
                         : "Scanning checks USDA FoodData Central first, then Open Food Facts. Lookups send the barcode, not your name or food list; USDA also gets your key.")
                }

                // Developer-only: in the real app this would mix fake groceries (and Food Log
                // entries) into real data with no easy way to remove them. New users still get
                // "Try Sample Items" on the empty Kitchen screen.
                #if DEBUG
                Section {
                    Button("Add Sample Items") {
                        SampleData.insertSampleGroceries(into: modelContext)
                    }
                } footer: {
                    Text("Developer builds only. Adds demo items to your real data.")
                }
                #endif

                Section("About") {
                    Text(FoodState.disclaimer)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    LabeledContent("Data", value: "Saved on this iPhone")
                    NavigationLink("Privacy Policy") { PrivacyPolicyView() }
                    LabeledContent("Version", value: appVersion)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            // Re-check whenever the user returns, e.g. after changing it in iOS Settings.
            .task(id: scenePhase) {
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                notificationsDenied = status == .denied
            }
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}

#Preview {
    SettingsView()
        .modelContainer(SampleData.previewContainer)
}
