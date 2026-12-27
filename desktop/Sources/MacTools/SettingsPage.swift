import SwiftUI

struct SettingsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    var body: some View {
        @Bindable var preferences = model.preferences
        GeometryReader { proxy in
            let compact = proxy.size.height < 560
            let inset: CGFloat = compact ? 20 : 26
            VStack(alignment: .leading, spacing: compact ? 14 : 18) {
                Heading(lang("设置", "Settings")) {}
                VStack(alignment: .leading, spacing: compact ? 13 : 18) {
                    label("circle.lefthalf.filled", lang("外观", "Appearance"))
                    AppearanceChoices(selection: $preferences.appearance)
                        .frame(height: compact ? 137 : 170)
                }
                .padding(inset)
                .panelCard()
                VStack(spacing: 0) {
                    HStack {
                        label("globe", lang("界面语言", "Language"))
                        Spacer(minLength: 16)
                        LanguageChoices(selection: $preferences.language)
                            .frame(width: 348)
                    }
                    .frame(height: compact ? 75 : 86)
                    Rule()
                    HStack {
                        label("timer", lang("监控刷新间隔", "Refresh interval"),
                              subtitle: lang("用于仪表盘和实时监控", "For Overview and Monitor"))
                        Spacer(minLength: 16)
                        IntervalControl(preferences: preferences)
                    }
                    .frame(height: compact ? 82 : 98)
                }
                .padding(.horizontal, inset)
                .panelCard()
                Spacer(minLength: 0)
            }
        }
    }

    private func label(_ icon: String, _ title: String, subtitle: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 20)).frame(width: 26)
                .foregroundStyle(colors.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 17, weight: .semibold))
                if let subtitle {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(colors.secondary)
                }
            }
        }
    }
}

private struct AppearanceChoices: View {
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Appearance
    @ViewState private var hovered: Appearance?

    private func label(_ choice: Appearance) -> String {
        switch choice {
        case .system: lang("跟随系统", "System")
        case .light: lang("浅色", "Light")
        case .dark: lang("深色", "Dark")
        }
    }

    var body: some View {
        HStack(spacing: 20) {
            ForEach(Appearance.allCases, id: \.self) { choice in
                let selected = selection == choice
                Button {
                    selection = choice
                } label: {
                    VStack(spacing: 10) {
                        ThemeSample(mode: choice)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .padding(4)
                            .overlay {
                                RoundedRectangle(cornerRadius: 15)
                                    .strokeBorder(selected ? colors.blue : hovered == choice
                                        ? colors.secondary.opacity(0.42) : .clear, lineWidth: 2)
                            }
                        HStack(spacing: 6) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? colors.blue : colors.secondary.opacity(0.6))
                            Text(label(choice)).fontWeight(selected ? .semibold : .regular)
                        }
                        .font(.system(size: 14))
                        .frame(height: 20)
                        .foregroundStyle(selected ? colors.text : colors.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { over in hovered = over ? choice : nil }
                .accessibilityLabel(label(choice))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.appearance." + choice.rawValue)
            }
        }
        .animation(reduceMotion ? nil : DesktopMotion.slide, value: selection)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(lang("外观", "Appearance"))
    }
}

// Small diagrams of the actual dashboard. Both halves share one coordinate
// system so the light/dark split remains aligned as the window resizes.
private struct ThemeSample: View {
    let mode: Appearance

    var body: some View {
        Canvas { context, size in
            if mode != .dark { paint(in: context, size: size, dark: false) }
            if mode != .light {
                if mode == .system {
                    context.clip(to: Path(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height)))
                }
                paint(in: context, size: size, dark: true)
            }
        }
        .accessibilityHidden(true)
    }

    private func paint(in context: GraphicsContext, size: CGSize, dark: Bool) {
        let w = size.width, h = size.height
        let canvas = Color(white: dark ? 0.09 : 0.936)
        let panel = Color(white: dark ? 0.18 : 1)
        let line = Color(white: dark ? 0.34 : 0.855)
        let ink = Color(white: dark ? 0.85 : 0.29)
        let palette = Palette(dark: dark, highContrast: false)
        func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                   _ radius: CGFloat, _ color: Color) {
            let rect = CGRect(x: x * w, y: y * h, width: width * w, height: height * h)
            context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
        }
        block(0, 0, 1, 1, 0, canvas)
        for index in 0..<3 {
            block(0.046 + CGFloat(index) * 0.036, 0.095, 0.018, 0.018 * w / h, 6, line)
        }
        block(0.856, 0.095, 0.098, 0.033, 3, line)
        block(0.041, 0.215, 0.092, 0.16, 5, panel)
        for index in 0..<4 {
            block(0.066, 0.27 + CGFloat(index) * 0.163, 0.042, 0.055, 3, index == 0 ? ink : line)
        }
        block(0.168, 0.21, 0.484, 0.68, 7, panel)
        block(0.211, 0.31, 0.117, 0.052, 4, ink)
        block(0.211, 0.43, 0.215, 0.027, 3, line)
        var curve = Path()
        let values: [CGFloat] = [0.73, 0.68, 0.71, 0.59, 0.64, 0.53, 0.67, 0.63, 0.72, 0.64, 0.57, 0.64, 0.61]
        for (i, value) in values.enumerated() {
            let point = CGPoint(x: (0.211 + 0.4 * CGFloat(i) / CGFloat(values.count - 1)) * w, y: value * h)
            if i == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
        }
        context.stroke(curve, with: .color(palette.blue), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        block(0.686, 0.21, 0.27, 0.68, 7, panel)
        for index in 0..<2 {
            let y: CGFloat = index == 0 ? 0.335 : 0.613
            block(0.725, y, 0.082, 0.04, 3, ink)
            block(0.725, y + 0.096, 0.19, 0.045, 4, line)
            block(0.725, y + 0.096, index == 0 ? 0.129 : 0.105, 0.045, 4,
                  index == 0 ? palette.orange : palette.violet)
        }
    }
}

private struct LanguageChoices: View {
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Language
    @ViewState private var hovered: Language?

    private func label(_ item: Language) -> String {
        switch item {
        case .system: lang("跟随系统", "System")
        case .zh: "简体中文"
        case .en: "English"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Language.allCases, id: \.self) { item in
                let selected = selection == item
                Button { selection = item } label: {
                    Text(label(item))
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .foregroundStyle(selected || hovered == item ? colors.text : colors.secondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { over in hovered = over ? item : nil }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.language." + item.rawValue)
            }
        }
        .background {
            GeometryReader { proxy in
                let width = proxy.size.width / CGFloat(Language.allCases.count)
                let index = Language.allCases.firstIndex(of: selection) ?? 0
                RoundedRectangle(cornerRadius: 9)
                    .fill(colors.dark ? Color(white: 0.30) : .white)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(colors.highContrast ? colors.secondary : colors.divider, lineWidth: 0.6)
                    }
                    .shadow(color: .black.opacity(colors.dark ? 0.20 : 0.09), radius: 2, y: 1)
                    .frame(width: width)
                    .offset(x: width * CGFloat(index))
                    .animation(reduceMotion ? nil : DesktopMotion.slide, value: selection)
            }
        }
        .padding(4)
        .background(colors.dark ? Color(white: 0.087) : Color(white: 0.944),
                    in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(lang("界面语言", "Language"))
    }
}

private struct IntervalControl: View {
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let preferences: Preferences

    var body: some View {
        HStack(spacing: 0) {
            step(.decrease)
            Menu {
                ForEach(preferences.intervalChoices, id: \.self) { amount in
                    Button { preferences.interval = amount } label: {
                        if preferences.interval == amount {
                            Label(preferences.intervalLabel(amount), systemImage: "checkmark")
                        } else {
                            Text(preferences.intervalLabel(amount))
                        }
                    }
                }
            } label: {
                // AppKit reorders images in native menu titles. Keep its full
                // hit area and draw the centered value independently below.
                Text("")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 150, height: 34)
            .contentShape(Rectangle())
            .overlay {
                Text(preferences.intervalLabel(preferences.interval))
                    .monospacedDigit()
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(colors.text)
                    .contentTransition(reduceMotion ? .identity : .numericText(value: preferences.interval))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: preferences.interval)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(colors.secondary).padding(.trailing, 11)
                    }
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .accessibilityLabel(lang("监控刷新间隔", "Refresh interval"))
            .accessibilityValue(preferences.intervalLabel(preferences.interval))
            .accessibilityIdentifier("settings.interval")
            step(.increase)
        }
        .padding(4)
        .background(colors.dark ? Color(white: 0.087) : Color(white: 0.944),
                    in: RoundedRectangle(cornerRadius: 12))
    }

    private func step(_ direction: Preferences.IntervalStep) -> some View {
        let minus = direction == .decrease
        let allowed = preferences.canStep(direction)
        return Button {
            preferences.stepInterval(direction)
        } label: {
            Image(systemName: minus ? "minus" : "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(allowed ? colors.text : colors.secondary.opacity(0.42))
                .frame(width: 36, height: 34)
                .background(colors.dark ? Color(white: 0.25) : .white, in: RoundedRectangle(cornerRadius: 9))
                .shadow(color: .black.opacity(0.07), radius: 1.5, y: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!allowed)
        .accessibilityLabel(minus ? lang("减少半秒", "Decrease by half a second") : lang("增加半秒", "Increase by half a second"))
        .accessibilityIdentifier("settings.interval." + (minus ? "minus" : "plus"))
    }
}
