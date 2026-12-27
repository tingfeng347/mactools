import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case dashboard, monitor, uninstall, clean, software, tools, settings

    var id: String { rawValue }

    func title(_ language: Language) -> String {
        switch self {
        case .dashboard: language("仪表盘", "Overview")
        case .monitor: language("监控", "Monitor")
        case .uninstall: language("卸载", "Uninstall")
        case .clean: language("清理", "Clean")
        case .software: language("软件", "Software")
        case .tools: language("工具", "Tools")
        case .settings: language("设置", "Settings")
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.50percent"
        case .monitor: "waveform.path.ecg"
        case .uninstall: "square.grid.2x2"
        case .clean: "paintbrush"
        case .software: "shippingbox"
        case .tools: "wrench.and.screwdriver"
        case .settings: "gearshape"
        }
    }
}

enum Language: String, CaseIterable {
    case system, zh, en

    func resolved(preferred: [String] = Locale.preferredLanguages) -> Self {
        if self != .system { return self }
        return preferred.first?.lowercased().hasPrefix("zh") == true ? .zh : .en
    }

    func callAsFunction(_ chinese: String, _ english: String) -> String {
        resolved() == .zh ? chinese : english
    }

    var locale: Locale { Locale(identifier: resolved() == .zh ? "zh-Hans" : "en") }
}

enum Appearance: String, CaseIterable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor @Observable
final class Preferences {
    private let defaults: UserDefaults?
    var appearance: Appearance {
        didSet { defaults?.set(appearance.rawValue, forKey: "appearance") }
    }
    var language: Language {
        didSet { defaults?.set(language.rawValue, forKey: "language") }
    }
    var interval: Double {
        didSet { defaults?.set(interval, forKey: "interval") }
    }

    static let intervalRange = 0.5...60.0

    enum IntervalStep: Double {
        case decrease = -0.5
        case increase = 0.5
    }

    func canStep(_ step: IntervalStep) -> Bool {
        Self.intervalRange.contains(interval + step.rawValue)
    }

    func stepInterval(_ step: IntervalStep) {
        // A held button can repeat before the next layout pass.
        guard canStep(step) else { return }
        interval += step.rawValue
    }

    var intervalChoices: [Double] {
        Set([0.5, 1, 2, 3, 5, 10, 15, 30, 60, interval]).sorted()
    }

    static func validInterval(_ value: Double) -> Double {
        intervalRange.contains(value) ? value : 2
    }

    init(defaults: UserDefaults, arguments: [String]) {
        let languageOverride = arguments.value(after: "--language").flatMap(Language.init)
        let appearanceOverride = arguments.value(after: "--appearance").flatMap(Appearance.init)
        // Explicit UI previews should never overwrite personal preferences.
        self.defaults = (languageOverride != nil || appearanceOverride != nil) ? nil : defaults
        language = languageOverride ?? defaults.string(forKey: "language").flatMap(Language.init) ?? .system
        appearance = appearanceOverride ?? defaults.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        interval = Self.validInterval(defaults.double(forKey: "interval"))
    }

    func intervalLabel(_ value: Double) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...1)).locale(language.locale))
        return language("\(number) 秒", value == 1 ? "1 second" : "\(number) seconds")
    }
}

extension Array where Element == String {
    func value(after flag: String) -> String? {
        guard let index = firstIndex(of: flag), index + 1 < count else { return nil }
        return self[index + 1]
    }
}

private enum LanguageKey: EnvironmentKey {
    static let defaultValue = Language.system
}

extension EnvironmentValues {
    var language: Language {
        get { self[LanguageKey.self] }
        set { self[LanguageKey.self] = newValue }
    }
}

// The command line SDK can ship the @State macro declaration without its
// plugin. Naming the public property wrapper explicitly also works with Xcode.
typealias ViewState<Value> = SwiftUI.State<Value>
