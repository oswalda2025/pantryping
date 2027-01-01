//
//  TextColors.swift
//  Pantry Ping
//

import SwiftUI
import UIKit

// Text versions of the status colors. The system's orange, red and green are too faint for
// small text on a light screen (2.2 to 3.6 to 1; readable text needs 4.5), and its red is
// also just short on a dark sheet. Icons and swipe buttons keep the system colors.
extension UIColor {
    nonisolated static let warningText = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0x9A / 255, green: 0x4B / 255, blue: 0, alpha: 1)
    }
    nonisolated static let dangerText = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0x69 / 255, blue: 0x61 / 255, alpha: 1)
            : UIColor(red: 0xC4 / 255, green: 0, blue: 0x1A / 255, alpha: 1)
    }
    nonisolated static let successText = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGreen : UIColor(red: 0x1B / 255, green: 0x6B / 255, blue: 0x30 / 255, alpha: 1)
    }
}

extension Color {
    static let warningText = Color(uiColor: .warningText)
    static let dangerText = Color(uiColor: .dangerText)
    static let successText = Color(uiColor: .successText)
}
