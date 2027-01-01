//
//  OnboardingView.swift
//  Pantry Ping
//

import SwiftUI

// Shown on first launch: welcome → your name → who it's for → Casual or Fitness.
// Everything is saved on this iPhone; there's no account or password.
struct OnboardingView: View {
    // @AppStorage reads and writes a value in UserDefaults, and redraws when it changes.
    @AppStorage(ProfileKeys.name) private var savedName = ""
    @AppStorage(ProfileKeys.householdType) private var savedHousehold = ""
    @AppStorage(ProfileKeys.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @AppStorage(AppMode.storageKey) private var savedMode = AppMode.defaultForExistingInstalls

    // An enum for the steps keeps the flow in one obvious order.
    private enum Step {
        case welcome, name, household, mode
    }

    @State private var step = Step.welcome
    @State private var name = ""
    @State private var household: HouseholdType?
    @State private var mode: AppMode?
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            switch step {
            case .welcome: welcome
            case .name: nameStep
            case .household: householdStep
            case .mode: modeStep
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .animation(.default, value: step)
    }

    // MARK: - Steps

    private var welcome: some View {
        VStack(spacing: 20) {
            // At the largest text sizes the welcome text doesn't fit, so it scrolls;
            // the button stays pinned below.
            ScrollView {
                VStack(spacing: 20) {
                    welcomeText
                    Label("No account needed. Your food list is saved on this iPhone.", systemImage: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center)
            primaryButton("Get Started") { step = .name }
        }
    }

    private var welcomeText: some View {
        VStack(spacing: 20) {
            Image(systemName: "refrigerator.fill")
                .font(.system(size: 56))
                .foregroundStyle(.white)
                .frame(width: 110, height: 110)
                .background(.tint, in: RoundedRectangle(cornerRadius: 26))
                .accessibilityHidden(true)
            Text("Welcome to Pantry Ping")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text("Know what food you have, how much is left, and what to use next — before it goes to waste.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 40)
    }

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    backButton { step = .welcome }
                    Text("What should we call you?")
                        .font(.largeTitle.bold())
                    TextField("Your name", text: $name)
                        .textContentType(.givenName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .onSubmit { step = .household }
                        .focused($isNameFocused)
                        .padding()
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    Text("Used to greet you. You can change it later in Settings.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            primaryButton(trimmedName.isEmpty ? "Skip" : "Continue") { step = .household }
        }
        .onAppear { isNameFocused = true }
    }

    private var householdStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Scrolls on small iPhones or with large text sizes; the button stays pinned below.
            ScrollView {
                householdChoices
            }
            .scrollBounceBehavior(.basedOnSize)
            primaryButton("Continue") { step = .mode }
                .disabled(household == nil)
        }
    }

    private var modeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    backButton { step = .household }
                    Text("How much detail?")
                        .font(.largeTitle.bold())
                    Text("Both track the same kitchen. You can switch any time in Settings, and nothing is lost.")
                        .foregroundStyle(.secondary)
                    ForEach(AppMode.allCases) { option in
                        choiceCard(title: option.title, subtitle: option.subtitle, systemImage: option.systemImage,
                                   isSelected: mode == option) {
                            withAnimation { mode = option }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            primaryButton("Start Using Pantry Ping", action: finish)
                .disabled(mode == nil)
        }
    }

    private var householdChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            backButton { step = .name }
            Text("Who's Pantry Ping for?")
                .font(.largeTitle.bold())
            Text("Here are a few tips to get you started. Every feature works for everyone.")
                .foregroundStyle(.secondary)

            ForEach(HouseholdType.allCases) { option in
                choiceCard(title: option.title, subtitle: option.subtitle, systemImage: option.systemImage,
                           isSelected: household == option) {
                    withAnimation { household = option }
                }
            }

            if let household {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(household.tips, id: \.self) { tip in
                        Label(tip, systemImage: "lightbulb")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
    }

    // MARK: - Pieces

    private func choiceCard(title: String, subtitle: String, systemImage: String, isSelected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(isSelected ? .white : Color.accentColor)
                    .frame(width: 48, height: 48)
                    .background(isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        // Wrap onto as many lines as needed instead of cutting off with "…".
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private func backButton(action: @escaping () -> Void) -> some View {
        Button("Back", systemImage: "chevron.left", action: action)
            .labelStyle(.titleAndIcon)
    }

    // MARK: - Saving

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func finish() {
        guard let household, let mode else { return }
        savedName = trimmedName
        savedHousehold = household.rawValue
        savedMode = mode
        // iOS keeps Keychain items when an app is deleted, so a key from an earlier install goes now.
        USDAKeyStore.shared.save("")
        // Setting this last closes the onboarding screen.
        hasCompletedOnboarding = true
    }
}

#Preview {
    OnboardingView()
}
