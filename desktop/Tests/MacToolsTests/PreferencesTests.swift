import Foundation
import Testing
@testable import MacTools

@Test func languageResolvesChineseEnglishAndFallback() {
    #expect(Language.system.resolved(preferred: ["zh-Hans", "en"]) == .zh)
    #expect(Language.system.resolved(preferred: ["ja-JP", "en"]) == .en)
    #expect(Language.zh.resolved(preferred: ["en"]) == .zh)
    #expect(Language.en("中文", "English") == "English")
}

@Test @MainActor func preferencesPersistAndOverridesAreTemporary() throws {
    let name = "test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let saved = Preferences(defaults: defaults, arguments: [])
    #expect(saved.interval == 2)
    saved.language = .en
    saved.appearance = .dark
    saved.interval = 1.5

    let preview = Preferences(defaults: defaults, arguments: ["--language", "zh", "--appearance", "light"])
    #expect(preview.language == .zh)
    #expect(preview.appearance == .light)
    preview.interval = 5

    let second = Preferences(defaults: defaults, arguments: [])
    #expect(second.interval == 1.5)
    #expect(second.language == .en)
    #expect(second.appearance == .dark)
    for value: Double in [-1, 0, 0.1, 61, .infinity, .nan] {
        #expect(Preferences.validInterval(value) == 2)
    }
}

@Test @MainActor func holdingIntervalButtonsReadsCurrentValueAndStopsAtLimits() {
    let preferences = Preferences(defaults: .standard, arguments: ["--language", "en"])
    // The same action can fire more than once before SwiftUI redraws the row.
    let increase = { preferences.stepInterval(.increase) }
    let decrease = { preferences.stepInterval(.decrease) }
    preferences.interval = 0.5
    decrease()
    #expect(preferences.interval == 0.5)
    #expect(!preferences.canStep(.decrease))
    for halfSeconds in 2...120 {
        #expect(preferences.canStep(.increase))
        increase()
        #expect(preferences.interval == Double(halfSeconds) / 2)
    }
    increase()
    #expect(preferences.interval == 60)
    #expect(!preferences.canStep(.increase))
    for halfSeconds in (1..<120).reversed() {
        #expect(preferences.canStep(.decrease))
        decrease()
        #expect(preferences.interval == Double(halfSeconds) / 2)
    }
}

@Test @MainActor func customIntervalsStayInSortedLocalizedMenu() {
    let preferences = Preferences(defaults: .standard, arguments: ["--language", "en"])
    preferences.interval = 60
    #expect(preferences.intervalChoices == [0.5, 1, 2, 3, 5, 10, 15, 30, 60])
    preferences.stepInterval(.decrease)
    #expect(preferences.intervalChoices == [0.5, 1, 2, 3, 5, 10, 15, 30, 59.5, 60])
    #expect(preferences.intervalLabel(preferences.interval) == "59.5 seconds")
    #expect(preferences.intervalLabel(1) == "1 second")
    preferences.language = .zh
    #expect(preferences.intervalLabel(0.5) == "0.5 秒")
    #expect(preferences.intervalLabel(60) == "60 秒")
}
