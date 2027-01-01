//
//  GroceryRow.swift
//  Pantry Ping
//

import SwiftUI

// One grocery in a list: name, where it is, and how urgent it is.
struct GroceryRow: View {
    let item: GroceryItem
    // Whether the kitchen holds more packages of the same product.
    let hasOtherPackages: Bool
    @Environment(\.now) private var now
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let status = item.expirationStatus(now: now)

        Group {
            if typeSize.isAccessibilitySize {
                // The largest text sizes can't fit three columns: stack them, with the
                // urgency icon next to the countdown it belongs to.
                VStack(alignment: .leading, spacing: 4) {
                    details
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        statusIcon(status)
                        countdown(status)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    // The product photo when there is one; otherwise the urgency icon.
                    // Either way the urgency text on the right says it in words.
                    if let photo = item.product?.photoData {
                        ProductThumbnail(data: photo, size: 36)
                    } else {
                        statusIcon(status)
                            .frame(width: 28)
                    }
                    details
                    Spacer(minLength: 8)
                    countdown(status)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.vertical, 2)
        // Reads the whole row as one sentence in VoiceOver.
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.displayName)
                .font(.body.weight(.medium))
            Text(locationLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if item.shouldSuggestUseByDate {
                Text("Add a use-by date?")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
        }
        // Wrap rather than cut off at large text sizes.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func statusIcon(_ status: ExpirationStatus) -> some View {
        Image(systemName: status.systemImage)
            .font(.title3)
            .foregroundStyle(status.tint)
            .accessibilityHidden(true)
    }

    private func countdown(_ status: ExpirationStatus) -> some View {
        FreshnessText(text: item.freshnessText(now: now))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(freshnessColor(for: status))
    }

    // "Pantry · 279 g · 4.5 servings", or "Freezer · Frozen" once the food state has changed.
    private var locationLine: String {
        var parts = [item.storageLocation.displayName]
        if item.foodState != .fresh {
            parts.append(item.foodState.displayName)
        }
        if item.hasMeaningfulAmount {
            parts.append(item.remainingText)
        }
        // With several open packages of the same product, the purchase date tells them apart.
        if hasOtherPackages {
            parts.append(item.purchaseLabel)
        }
        return parts.joined(separator: " · ")
    }

    private func freshnessColor(for status: ExpirationStatus) -> Color {
        switch status {
        case .expired: .dangerText
        case .urgent: .warningText
        default: .secondary
        }
    }
}

// The countdown on the right of a row. Long labels like "Past date · yesterday" break at
// the "·" instead of wherever the line runs out, so no line starts with a stray dot.
// VoiceOver still reads it as one phrase.
struct FreshnessText: View {
    let text: String

    var body: some View {
        Text(text.replacingOccurrences(of: " · ", with: "\n"))
            .accessibilityLabel(text)
    }
}
