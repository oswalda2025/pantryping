//
//  SearchTextTests.swift
//  Pantry PingTests
//

import Testing
@testable import Pantry_Ping

struct SearchTextTests {
    // Keyboards add a space after a suggested word; pasted text can bring a new line.
    @Test(arguments: ["Yogurt", "Yogurt ", "  yogurt", "\n Yogurt \t\n", "Greek Yogurt", " Greek Yogurt ", "", "   ", "\n"])
    func matches(typed: String) {
        #expect(typed.finds("Greek Yogurt"))
    }

    @Test(arguments: ["Kiwi", "Greek  Yogurt", "GreekYogurt", "Yogurt Greek"])
    func doesNotMatch(typed: String) {
        #expect(!typed.finds("Greek Yogurt"))
    }

    // With nothing typed, no name is read: reading a food's name loads its photo.
    @Test(arguments: ["", "   ", " \n\t "])
    func anEmptySearchReadsNoName(typed: String) {
        var reads = 0
        func name() -> String { reads += 1; return "Greek Yogurt" }
        // Called outside #expect, which would work the name out itself before the call.
        let found = typed.finds(name())
        #expect(found)
        #expect(reads == 0)
    }

    @Test func aTypedSearchReadsTheName() {
        var reads = 0
        func name() -> String { reads += 1; return "Greek Yogurt" }
        let found = "Yogurt ".finds(name())
        #expect(found)
        #expect(reads == 1)
    }

    @Test func caseAccentsAndLeadingZerosStayAsBefore() {
        #expect("creme fraiche ".finds("Crème Fraîche"))
        #expect(" 00123".finds("Code 00123"))
        #expect(!"00123".finds("Code 123"))
        #expect(" 00123 ".searchTerm == "00123")
    }
}
