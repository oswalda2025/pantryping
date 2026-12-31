//
//  PrivacyPolicyView.swift
//  Pantry Ping
//

import SwiftUI

// The privacy policy, readable without a connection. Keep it true: update it, and the App Store
// privacy answers, whenever the app starts storing or sending something new.
struct PrivacyPolicyView: View {
    private struct Part: Identifiable {
        let title: String
        let text: String
        var id: String { title }
    }

    private let parts = [
        Part(title: "The Short Version",
             text: "Pantry Ping has no account, ads, or analytics. The developer doesn't run a server and doesn't receive your food list, photos, or profile."),
        Part(title: "What's Saved on Your iPhone",
             text: "The name you enter (optional), who the app is set up for, and your settings; your food, dates, prices, notes, meals, food log, shopping list, and product photos; and your USDA key if you add one. This is only used to run the app."),
        Part(title: "Barcode Lookup",
             text: "When you scan or type a barcode you haven't saved before, Pantry Ping sends it to Open Food Facts. If you added your own USDA key, it first sends the barcode and your key to USDA FoodData Central, then asks Open Food Facts if USDA has no match or can't be reached. Like any internet service, they also receive your IP address and basic technical details, such as the app's name. Your name, food list, and photos are never sent. These services handle requests under their own policies. To avoid lookups, add items by hand."),
        Part(title: "Camera and Photos",
             text: "The camera is used to scan barcodes and take product photos. Pantry Ping only receives the library photos you choose. Photos are saved in the app and aren't sent to the developer."),
        Part(title: "Reminders",
             text: "Reminders are created on your iPhone and can show food names on your Lock Screen. You can turn them off in Settings."),
        Part(title: "Backups",
             text: "If you back up your iPhone with iCloud or a computer, the backup may include Pantry Ping's data."),
        Part(title: "Keeping and Deleting Data",
             text: "Your data stays until you delete it. You can delete items in the app and clear your name or USDA key in Settings. If you use Start Fresh after a database problem, the old file is kept on your iPhone. Deleting the app removes its data from your iPhone, but not from backups you already have. The exception is a USDA key: iOS may keep it in secure storage, so clear it in Settings first. The developer can't delete lookup records held by Open Food Facts or USDA; please contact them directly."),
        Part(title: "Your Choices",
             text: "You can turn off camera and notification access for Pantry Ping in iOS Settings at any time."),
        Part(title: "Changes and Questions",
             text: "If this policy changes, this page and its date will be updated. For privacy questions, use the support link on Pantry Ping's App Store page."),
    ]

    var body: some View {
        List {
            ForEach(parts) { part in
                Section(part.title) {
                    Text(part.text)
                        .font(.callout)
                }
            }
            Section {
                if let url = URL(string: "https://world.openfoodfacts.org/privacy") {
                    Link("Open Food Facts Privacy Policy", destination: url)
                }
                if let url = URL(string: "https://www.usda.gov/privacy-policy") {
                    Link("USDA Privacy Policy", destination: url)
                }
            } footer: {
                Text("Last updated December 26, 2026")
            }
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { PrivacyPolicyView() }
}
