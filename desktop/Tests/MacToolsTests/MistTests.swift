import Foundation
import SwiftUI
import Testing
@testable import MacTools

@Test func mistSeparatesLocationFocusAndSelection() {
    let light = Palette(dark: false, highContrast: false)
    #expect(light.sidebar == Color(rgb: 0xF6F6F6))
    #expect(light.background == Color(rgb: 0xFBFBFA))
    #expect(light.notice == Color(rgb: 0xFFFFFF))
    #expect(Palette(dark: true, highContrast: false).notice == Color(rgb: 0x2C2C2E))
    #expect(light.selection == Color(rgb: 0xE6EAF2))
    #expect(light.checked == Color(rgb: 0xEFF3FA))
    for p in [light, Palette(dark: true, highContrast: false)] {
        let colors = [p.background, p.sidebar, p.selection, p.hover, p.checked, p.checkedHover, p.viewed]
        #expect(Set(colors).count == colors.count)
    }
}

@Test func softwareDetailsDoNotOpenArbitraryLocalOrCredentialURLs() {
    func link(_ value: String) -> URL? {
        PackageInfo(name: "demo", source: "formula", title: "Demo",
                    version: "1", description: "", homepage: value).website
    }
    for url in ["", "file:///tmp/demo", "https://", "http://example.org", "https://demo@example.org"] {
        #expect(link(url) == nil)
    }
    #expect(link("https://example.org/help")?.host == "example.org")
}

@Test func diagnosticsRemainCompatibleWithTextOnlyReports() throws {
    let plain = Data(#"{"success":true,"output":"Report"}"#.utf8)
    let original = try JSONDecoder().decode(ActionResult.self, from: plain)
    #expect(original.checks == nil)
    for status in ["OK", "SKIP", "WARN", "FAIL"] {
        let row = DiagnosticCheck(id: "network", title: "Network", status: status, detail: "")
        #expect(row.needsAttention == ["WARN", "FAIL"].contains(status))
    }
}

@Test func menuOrderMatchesNavigationShortcuts() {
    #expect(Page.allCases.map(\.id) == ["dashboard","monitor","software","uninstall","clean","tools","settings"])
    for language in [Language.en, .zh] {
        #expect(Set(Page.allCases.map { $0.title(language) }).count == Page.allCases.count)
    }
}
