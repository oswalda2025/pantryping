//
//  SearchText.swift
//  Pantry Ping
//

import Foundation

// The one rule for every search box.
extension String {
    // What was typed, as searched for: spaces and new lines around it don't count.
    var searchTerm: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    // Whether this, typed in a search box, finds `name`. With nothing typed it finds everything
    // without reading the name: reading a food's name loads its product, photo included.
    func finds(_ name: @autoclosure () -> String) -> Bool {
        let term = searchTerm
        return term.isEmpty || name().localizedStandardContains(term)
    }
}
