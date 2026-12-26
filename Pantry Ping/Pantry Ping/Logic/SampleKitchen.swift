//
//  SampleKitchen.swift
//  Pantry Ping
//

import Foundation
import Observation
import SwiftData

// "Try Sample Items" opens a separate kitchen instead of adding demo food to the real one:
// someone whose food is all used up would otherwise get made-up meals in their own history.
// The samples live in their own in-memory database, so nothing done there can reach real
// data, and closing the app is the same as leaving.
@MainActor
@Observable
final class SampleKitchen {
    let realContainer: ModelContainer
    // nil while the real kitchen is showing.
    private var sampleContainer: ModelContainer?
    // Goes up on every move between kitchens, so the screens can be rebuilt from scratch.
    private(set) var visit = 0

    // Every sample kitchen opened, kept until the app closes. Screens that are still closing
    // react to the next save, and one whose database is gone would crash. There's no telling
    // when the last of them is done, and a set of samples is tiny.
    @ObservationIgnored private var openedContainers: [ModelContainer] = []
    @ObservationIgnored private let saver: ChangeSaver
    @ObservationIgnored private let defaults: UserDefaults

    private static let locationKey = "lastStorageLocation"
    // The real one, kept on disk during a visit, because the app may be closed before `exit`.
    private static let realLocationKey = "lastStorageLocationBeforeSamples"

    init(realContainer: ModelContainer, saver: ChangeSaver? = nil, defaults: UserDefaults = .standard) {
        self.realContainer = realContainer
        self.saver = saver ?? .shared
        self.defaults = defaults
        restoreLocation()
    }

    var isOpen: Bool { sampleContainer != nil }
    var container: ModelContainer { sampleContainer ?? realContainer }

    // Opens a fresh set of samples. Does nothing if real changes can't be saved first: out of
    // sight, they'd be easy to lose. The usual "Changes Not Saved" alert then says why.
    func enter(now: Date = .now) {
        guard savesRealChanges(), let samples = try? SampleData.makeContainer(now: now) else { return }
        if !isOpen { defaults.set(defaults.string(forKey: Self.locationKey) ?? "", forKey: Self.realLocationKey) }
        openedContainers.append(samples)
        sampleContainer = samples
        visit += 1
    }

    func exit() {
        guard isOpen else { return }
        sampleContainer = nil
        visit += 1
        restoreLocation()
        // The saver is shared by both kitchens. Saving the real one, which has nothing new,
        // clears any failure left over from the samples.
        saver.save(realContainer.mainContext)
    }

    // Where a sample was stored says nothing about where real shopping goes.
    private func restoreLocation() {
        // Set only during a visit; "" means nothing had been stored yet.
        guard let location = defaults.string(forKey: Self.realLocationKey) else { return }
        defaults.set(location.isEmpty ? nil : location, forKey: Self.locationKey)
        defaults.removeObject(forKey: Self.realLocationKey)
    }

    private func savesRealChanges() -> Bool {
        let context = realContainer.mainContext
        // After "Not Now" a plain save fails quietly; this one says so again.
        if saver.hasUnsavedFailure { saver.retryAfterReturning(context) } else { saver.save(context) }
        return !saver.hasUnsavedFailure
    }
}
