//
//  TextColorContrastTests.swift
//  Pantry PingTests
//

import Testing
import UIKit
@testable import Pantry_Ping

// WCAG contrast of the app's text colors against every background they sit on.
@MainActor struct TextColorContrastTests {
    private func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let linear = [red, green, blue].map { value -> Double in
            let channel = Double(value)
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func statusTextIsReadableEverywhere(style: UIUserInterfaceStyle) {
        let colors: [(String, UIColor)] = [("warning", .warningText), ("danger", .dangerText), ("success", .successText)]
        // Sheets are "elevated": a lighter grey in Dark Mode.
        for level in [UIUserInterfaceLevel.base, .elevated] {
            let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.userInterfaceLevel = level }
            for background in [UIColor.systemBackground, .systemGroupedBackground, .secondarySystemGroupedBackground] {
                let behind = luminance(background.resolvedColor(with: traits))
                for (name, color) in colors {
                    let text = luminance(color.resolvedColor(with: traits))
                    let ratio = (max(text, behind) + 0.05) / (min(text, behind) + 0.05)
                    #expect(ratio >= 4.5, "\(name), level \(level.rawValue): \(ratio)")
                }
            }
        }
    }
}
