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
        #expect("Greek Yogurt".matches(search: typed))
    }

    @Test(arguments: ["Kiwi", "Greek  Yogurt", "GreekYogurt", "Yogurt Greek"])
    func doesNotMatch(typed: String) {
        #expect(!"Greek Yogurt".matches(search: typed))
    }

    @Test func caseAccentsAndLeadingZerosStayAsBefore() {
        #expect("Crème Fraîche".matches(search: "creme fraiche "))
        #expect("Code 00123".matches(search: " 00123"))
        #expect(!"Code 123".matches(search: "00123"))
        #expect(" 00123 ".searchTerm == "00123")
    }
}
