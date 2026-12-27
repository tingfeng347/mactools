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
