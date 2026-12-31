//
//  NumberField.swift
//  Pantry Ping
//

import SwiftUI

// Prices are always in US dollars, whatever region the phone is set to.
// Kept in one place so every screen shows money the same way.
enum Money {
    static let currencyCode = "USD"
    static let symbol = "$"

    // "$4.99"
    static func text(_ amount: Decimal) -> String {
        // US formatting too, so it reads "$4.99" rather than "US$4.99" in other regions.
        amount.formatted(.currency(code: currencyCode).locale(Locale(identifier: "en_US")))
    }
}

// A labeled row with a number field on the right, e.g. "Calories  [260] kcal".
// It edits text (not a number directly) so half-typed values like "4." aren't lost.
struct NumberField: View {
    let title: String
    @Binding var text: String
    var placeholder = "Optional"
    var suffix: String?
    // Grows with the text size, so what's typed isn't cut off.
    @ScaledMetric(relativeTo: .body) private var fieldWidth = 110

    var body: some View {
        FormRowLayout {
            Text(title)
        } value: {
            TextField(placeholder, text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: fieldWidth)
                .accessibilityLabel(title)
            if let suffix {
                Text(suffix)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// Side by side normally (e.g. an amount field and its unit picker); one above the other at
// the largest accessibility text sizes, so the field isn't squeezed to nothing.
struct AdaptiveStack<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout())
        layout { content }
    }
}

// A form row with a label on the left and its field on the right — or, at the largest
// accessibility text sizes where both can't fit on one line, the label above the field.
// `AnyLayout` switches between the two without rebuilding the field (so typing isn't lost).
struct FormRowLayout<Label: View, Value: View>: View {
    @ViewBuilder let label: Label
    @ViewBuilder let value: Value
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout())
        layout {
            label
            if !typeSize.isAccessibilitySize { Spacer() }
            HStack { value }
        }
    }
}

// Small colored text used to label suggested dates so they never look like entered ones.
struct SuggestedTag: View {
    var body: some View {
        Text("Suggested")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.purple.opacity(0.15), in: Capsule())
            .foregroundStyle(.primary) // Purple text on the purple tint was too faint.
            .accessibilityLabel("Suggested date")
    }
}

// Number keypads have no return key, so forms with number fields get a "Done" button
// above the keyboard, and dragging the form also dismisses the keyboard.
struct KeyboardDoneButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        // Asks whichever field has the keyboard to give it up.
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}

extension View {
    // Says why a form can't be saved. A row in the form could be off screen, and VoiceOver
    // wouldn't mention it.
    func problemAlert(_ problem: Binding<String?>) -> some View {
        alert("Couldn't Save", isPresented: Binding(
            get: { problem.wrappedValue != nil },
            set: { if !$0 { problem.wrappedValue = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(problem.wrappedValue ?? "")
        }
    }

    func keyboardDoneButton() -> some View {
        modifier(KeyboardDoneButton())
    }
}
