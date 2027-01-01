//
//  SearchText.swift
//  Pantry Ping
//

import Foundation

// The one rule for every search box.
extension String {
    // What was typed, as searched for: spaces and new lines around it don't count.
    var searchTerm: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func matches(search: String) -> Bool {
        search.searchTerm.isEmpty || localizedStandardContains(search.searchTerm)
    }
}
