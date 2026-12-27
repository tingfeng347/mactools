import SwiftUI

// Only graphics and actionable controls use color. The surrounding surfaces
// stay neutral so the hierarchy and contrast work in either appearance.
struct Palette {
    let dark: Bool
    let highContrast: Bool
    var strongInk = false

    private func gray(_ light: Double, _ dark: Double) -> Color {
        Color(white: self.dark ? dark : light)
    }

    var background: Color { gray(0.951, 0.079) }
    var card: Color { gray(1, 0.136) }
    var text: Color { gray(0.10, 0.98) }
    var secondary: Color { strongInk ? text : highContrast ? gray(0.19, 0.91) : gray(0.35, 0.72) }
    var divider: Color { highContrast ? gray(0.54, 0.61) : gray(0.89, 0.25) }
    var hover: Color { gray(0.915, 0.178) }
    var highlight: Color { gray(0.91, 0.225) }
    var selection: Color { dark ? gray(0, 0.205) : card }
    var blue: Color { dark ? Color(rgb: 0x76ACFF) : Color(rgb: 0x427CE9) }
    var violet: Color { dark ? Color(rgb: 0xCB9BF1) : Color(rgb: 0xA071D1) }
    var orange: Color { dark ? Color(rgb: 0xEEB571) : Color(rgb: 0xEFA05E) }
    var action: Color { dark ? Color(rgb: 0xA6B5FA) : Color(rgb: 0x485B9B) }
    var onAction: Color { dark ? Color(rgb: 0x141721) : .white }
}

extension EnvironmentValues {
    var palette: Palette {
        Palette(dark: colorScheme == .dark, highContrast: colorSchemeContrast == .increased, strongInk: strongInk)
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

private enum StrongInk: EnvironmentKey { static let defaultValue = false }

private enum PanelShade: EnvironmentKey {
    static let defaultValue: Double? = nil
}

private extension EnvironmentValues {
    var strongInk: Bool {
        get { self[StrongInk.self] }
        set { self[StrongInk.self] = newValue }
    }
    var panelShade: Double? {
        get { self[PanelShade.self] }
        set { self[PanelShade.self] = newValue }
    }
}

// Interpolate only the large neutral surfaces. Swap ink at their luminance
// crossover instead of blending opposing foreground and background colors.
struct ThemeTransition: ViewModifier, Animatable {
    @Environment(\.colorSchemeContrast) private var contrast
    nonisolated var progress: Double
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    nonisolated static func usesLightText(_ progress: Double) -> Bool { progress >= 0.56 }

    func body(content: Content) -> some View {
        let dark = Self.usesLightText(progress)
        let palette = Palette(dark: dark, highContrast: contrast == .increased)
        content
            .foregroundStyle(palette.text)
            .tint(palette.action)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.strongInk, (0.25...0.82).contains(progress))
            .environment(\.panelShade, 1 - 0.864 * progress)
            .background(Color(white: 0.951 - 0.872 * progress).ignoresSafeArea())
            .transaction { transaction in
                if progress > 0 && progress < 1 { transaction.animation = nil }
            }
    }
}

private struct Card: ViewModifier {
    @Environment(\.panelShade) private var shade
    @Environment(\.palette) var colors

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .background(shade.map { Color(white: $0) } ?? colors.card, in: shape)
            .overlay {
                if colors.dark || colors.highContrast {
                    shape.strokeBorder(colors.divider.opacity(colors.highContrast ? 1 : 0.55))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func panelCard() -> some View { modifier(Card()) }
}

struct Rule: View {
    @Environment(\.palette) private var colors
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(colors.divider)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}

struct IconButton: View {
    @Environment(\.palette) private var colors
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovering = false
    let label: String
    let symbol: String
    let action: () -> Void

    init(_ label: String, _ symbol: String, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(colors.secondary)
                .frame(width: 34, height: 34)
                .background(hovering && enabled ? colors.hover : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

struct PrimaryStyle: ButtonStyle {
    @Environment(\.palette) private var colors
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(height: 38)
            .foregroundStyle(colors.onAction)
            .background(colors.action, in: RoundedRectangle(cornerRadius: 10))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .contentShape(Rectangle())
    }
}

struct HoverStyle: ButtonStyle {
    @Environment(\.palette) private var colors
    @ViewState private var hovering = false
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(selected || configuration.isPressed ? colors.highlight : hovering ? colors.hover : .clear,
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct SearchField: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @FocusState private var focused: Bool
    let label: String
    let identifier: String
    @Binding var query: String

    init(_ label: String, query: Binding<String>, id: String) {
        self.label = label
        identifier = id
        _query = query
    }

    var body: some View {
        HStack(spacing: 7) {
            Button { focused = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(colors.secondary)
            }
            .buttonStyle(.plain)
            .help(lang("查找", "Find"))
            .accessibilityLabel(lang("查找", "Find"))
            .keyboardShortcut("f", modifiers: .command)
            TextField(label, text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
            if !query.isEmpty {
                Button { query = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(colors.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lang("清空搜索", "Clear search"))
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(colors.background, in: Capsule())
        .overlay(Capsule().strokeBorder(focused ? colors.action : colors.divider))
    }
}

struct Heading<Actions: View>: View {
    let title: String
    @ViewBuilder var actions: Actions

    init(_ title: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            actions
        }
        .frame(height: 38)
    }
}

struct Placeholder: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let title: String
    var symbol: String?
    var detail: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(colors.secondary)
            } else {
                ProgressView().controlSize(.regular)
            }
            Text(title).font(.headline)
            if let detail {
                Text(detail).textSelection(.enabled).foregroundStyle(colors.secondary)
                    .lineLimit(6).help(detail)
            }
            if let retry {
                Button(lang("重试", "Retry"), action: retry)
            }
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct OutputText: View {
    let value: String

    var body: some View {
        ScrollView {
            Text(verbatim: value)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
    }
}

struct ScanScopeToggle: View {
    @Environment(\.language) private var lang
    @Binding var extended: Bool
    let title: String
    let detail: String
    @ViewState private var confirming = false

    var body: some View {
        Toggle(title, isOn: Binding(get: { extended }, set: { value in
            if value { confirming = true } else { extended = false }
        }))
        .toggleStyle(.switch)
        .controlSize(.small)
        .fixedSize()
        .help(detail)
        .accessibilityIdentifier("scan.extended")
        .alert(title, isPresented: $confirming) {
            Button(lang("取消", "Cancel"), role: .cancel) {}
            Button(lang("开启", "Enable")) { extended = true }
        } message: {
            Text(detail)
        }
    }
}
