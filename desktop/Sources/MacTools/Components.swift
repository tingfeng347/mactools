import SwiftUI

// Only graphics and actionable controls use color. The surrounding surfaces
// stay neutral so the hierarchy and contrast work in either appearance.
struct Palette {
    let dark: Bool
    let highContrast: Bool
    var surfaceProgress: Double?
    private var strongInk: Bool { surfaceProgress.map { (0.25...0.82).contains($0) } ?? false }

    private func gray(_ light: Double, _ dark: Double) -> Color {
        Color(white: self.dark ? dark : light)
    }

    private func surface(_ light: UInt32, _ dark: UInt32) -> Color {
        guard let progress = surfaceProgress, progress > 0, progress < 1 else {
            return Color(rgb: self.dark ? dark : light)
        }
        func channel(_ shift: Int) -> Double {
            let start = Double((light >> shift) & 255)
            let end = Double((dark >> shift) & 255)
            return (start + progress * (end - start)) / 255
        }
        return Color(red: channel(16), green: channel(8), blue: channel(0))
    }

    var background: Color { surface(0xFBFBFA, 0x19191B) }
    var notice: Color { surface(0xFFFFFF, 0x2C2C2E) }
    var sidebar: Color { surface(0xF6F6F6, 0x272729) }
    var navText: Color { Color(rgb: dark ? 0x93CFFF : 0x225BAB) }
    var viewed: Color { Color(rgb: dark ? 0x36363B : 0xECEEF2) }
    var checked: Color { Color(rgb: dark ? 0x243B55 : 0xEFF3FA) }
    var checkedHover: Color { Color(rgb: dark ? 0x2C4665 : 0xE4ECF8) }
    var focus: Color { Color(rgb: dark ? 0x8ABCFF : 0x1765D0) }
    var grouped: Color { surface(0xF2F3F5, 0x232326) }
    var segment: Color { gray(0.91, 0.19) }
    var thumb: Color { gray(1, 0.37) }
    var card: Color { gray(1, 0.136) }
    var text: Color { gray(0.10, 0.98) }
    var secondary: Color { strongInk ? text : highContrast ? gray(0.19, 0.91) : gray(0.35, 0.72) }
    var divider: Color { highContrast ? gray(0.54, 0.61) : gray(0.89, 0.25) }
    var hover: Color { Color(rgb: dark ? 0x2A2B2F : 0xF0F0F1) }
    var highlight: Color { gray(0.91, 0.225) }
    var selection: Color { Color(rgb: dark ? 0x354460 : 0xE6EAF2) }
    var blue: Color { dark ? Color(rgb: 0x76ACFF) : Color(rgb: 0x216BD7) }
    var violet: Color { dark ? Color(rgb: 0xCB9BF1) : Color(rgb: 0xA071D1) }
    var orange: Color { dark ? Color(rgb: 0xEEB571) : Color(rgb: 0xEFA05E) }
    var action: Color { dark ? Color(rgb: 0x91BFFF) : Color(rgb: 0x2565CE) }
}

extension EnvironmentValues {
    var palette: Palette {
        Palette(dark: colorScheme == .dark, highContrast: colorSchemeContrast == .increased, surfaceProgress: surfaceProgress)
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

private enum SurfaceProgress: EnvironmentKey {
    static let defaultValue: Double? = nil
}

private extension EnvironmentValues {
    var surfaceProgress: Double? {
        get { self[SurfaceProgress.self] }
        set { self[SurfaceProgress.self] = newValue }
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
        let palette = Palette(dark: dark, highContrast: contrast == .increased, surfaceProgress: progress)
        content
            .foregroundStyle(palette.text)
            .tint(palette.action)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.surfaceProgress, progress)
            .background(palette.background.ignoresSafeArea())
            .transaction { transaction in
                if progress > 0 && progress < 1 { transaction.animation = nil }
            }
    }
}

struct Rule: View {
    @Environment(\.palette) private var colors
    @Environment(\.displayScale) private var scale
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(colors.divider)
            .frame(width: vertical ? 1 / scale : nil, height: vertical ? nil : 1 / scale)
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
            .foregroundStyle(.white)
            .background(colors.dark ? Color(rgb: 0x1567D9) : colors.action, in: Capsule())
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
            .background(selected || configuration.isPressed ? colors.viewed : hovering ? colors.hover : .clear,
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct SearchField: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @FocusState private var focused: Bool
    @ViewState private var expanded = false
    let compact: Bool
    let label: String
    let identifier: String
    @Binding var query: String

    init(_ label: String, query: Binding<String>, id: String, compact: Bool = false) {
        self.compact = compact
        self.label = label
        identifier = id
        _query = query
    }

    var body: some View {
        if compact {
            IconButton(label, query.isEmpty ? "magnifyingglass" : "magnifyingglass.circle.fill") { expanded = true }
                .accessibilityIdentifier(identifier + ".open")
                .keyboardShortcut("f", modifiers: .command)
                .popover(isPresented: $expanded, arrowEdge: .bottom) {
                    input.frame(width: 265).padding(12).onAppear { focused = true }
                }
        } else {
            input
        }
    }

    private var input: some View {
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
        .background(colors.sidebar, in: Capsule())
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(focused ? colors.focus : colors.divider, lineWidth: focused ? 2 : 1) }
        .clipShape(Capsule())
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

struct Segments<Choice: Hashable>: View {
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let choices: [Choice]
    @Binding var selection: Choice
    let label: (Choice) -> String
    let identifier: (Choice) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                Button {
                    selection = choice
                } label: {
                    Text(label(choice))
                        .font(.system(size: 14, weight: choice == selection ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == selection ? .isSelected : [])
                .accessibilityIdentifier(identifier(choice))
            }
        }
        .background {
            GeometryReader { proxy in
                let width = proxy.size.width / CGFloat(max(1, choices.count))
                Capsule()
                    .fill(colors.thumb)
                    .overlay { Capsule().strokeBorder(colors.divider, lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                    .frame(width: width)
                    .offset(x: width * CGFloat(choices.firstIndex(of: selection) ?? 0))
                    .animation(reduceMotion ? nil : DesktopMotion.slide, value: selection)
            }
        }
        .padding(3)
        .background(colors.segment, in: Capsule())
    }
}

struct RowActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.palette) private var colors
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(colors.action)
            .padding(.horizontal, 16)
            .frame(minWidth: 72, minHeight: 28)
            .background(hovered ? colors.highlight : colors.viewed, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
            .contentShape(Capsule())
            .onHover { hovered = $0 }
    }
}

struct SelectionBackground: ViewModifier {
    @Environment(\.controlActiveState) private var active
    @Environment(\.palette) private var colors
    @ViewState private var hovering = false
    let selected: Bool

    private var fill: Color {
        if selected {
            if active == .inactive { return colors.viewed }
            return hovering ? colors.checkedHover : colors.checked
        }
        return hovering ? colors.hover : .clear
    }

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovering = $0 }
    }
}

// A neutral monogram distinguishes missing local icons without implying
// that a process belongs to an installed app with a similar name.
struct InitialIcon: View {
    @Environment(\.palette) private var colors
    let name: String

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let initial = name.first(where: { $0.isLetter || $0.isNumber })
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(colors.secondary.opacity(0.13))
                .overlay {
                    Text(initial?.uppercased() ?? "·")
                        .font(.system(size: size * 0.52, weight: .semibold, design: .rounded))
                        .foregroundStyle(colors.secondary)
                }
        }
        .accessibilityHidden(true)
    }
}
