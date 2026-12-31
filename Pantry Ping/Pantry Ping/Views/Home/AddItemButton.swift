//
//  AddItemButton.swift
//  Pantry Ping
//

import SwiftUI

// The Kitchen's main action — add an item (scan a barcode or type one in) — as a large,
// filled round button centered at the bottom, where a thumb reaches it.
struct AddItemButton: View {
    let action: () -> Void

    // About 60 pt normally (a 15–20 % larger target than a toolbar button). It grows with
    // the text size but stops at 76 pt, so it never covers the list at the largest sizes.
    @ScaledMetric(relativeTo: .title2) private var scaledSize = 60
    private var size: CGFloat { min(scaledSize, 76) }

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.accentColor))
                // A light ring keeps the edge visible on dark backgrounds, where the
                // shadow alone disappears.
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add Item")
        .accessibilityHint("Scan a barcode or add an item by hand")
        // Icon-only, so at large text sizes a long press shows its name enlarged.
        .accessibilityShowsLargeContentViewer {
            Label("Add Item", systemImage: "plus")
        }
    }
}

#Preview {
    AddItemButton {}
        .padding()
}
