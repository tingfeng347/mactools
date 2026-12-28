import SwiftUI

struct SettingsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    @ViewState private var help = false

    var body: some View {
        @Bindable var preferences = model.preferences
        VStack(spacing: 0) {
            PageToolbar(title: lang("设置", "Settings"), refresh: false) {
                Spacer()
                IconButton(lang("使用指南", "Getting started"), "questionmark.circle") { help = true }
                    .accessibilityIdentifier("settings.help")
            }
            GeometryReader { proxy in
                let compact = proxy.size.height < 620
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 16 : 23) {
                        section(lang("外观", "Appearance")) {
                            HStack {
                                label("circle.lefthalf.filled", lang("主题", "Theme"))
                                Spacer(minLength: 14)
                                AppearanceChoices(selection: $preferences.appearance)
                                    .frame(width: min(506, proxy.size.width * 0.59), height: compact ? 110 : 133)
                            }
                            .padding(.vertical, compact ? 8 : 13)
                            Rule()
                            HStack {
                                label("globe", lang("界面语言", "Language"))
                                Spacer(minLength: 16)
                                LanguageChoices(selection: $preferences.language)
                            }
                            .frame(height: compact ? 49 : 58)
                        }
                        section(lang("实时监控", "Monitoring")) {
                            HStack {
                                label("timer", lang("刷新间隔", "Refresh interval"),
                                      subtitle: lang("影响总览和监控页", "For Overview and Monitor"))
                                Spacer(minLength: 16)
                                IntervalControl(preferences: preferences)
                            }
                            .frame(height: compact ? 62 : 73)
                        }
                        section(lang("软件更新", "Software updates")) {
                            HStack {
                                label("bell", lang("完成时发送系统通知", "Notify when updates finish"),
                                      subtitle: lang("使用其他应用时也能收到提醒", "Get a notification while using other apps"))
                                Spacer(minLength: 8)
                                UpdateNotificationPreference()
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                            }
                            .frame(height: compact ? 61 : 70)
                            Rule()
                            HStack {
                                label("rectangle.topthird.inset.filled", lang("通知预览", "Notification preview"))
                                Spacer(minLength: 12)
                                preview
                            }
                            .frame(height: compact ? 75 : 86)
                        }
                    }
                    .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 20)
                }
            }
        }
        .sheet(isPresented: $help) { GettingStarted() }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 17, weight: .semibold))
                .padding(.leading, 6).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 20)
                .background(colors.grouped, in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private var preview: some View {
        let latest = model.lastUpdate.flatMap { $0.result?.success == true ? $0 : nil }
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 23)).foregroundStyle(colors.action)
            VStack(alignment: .leading, spacing: 3) {
                Text(latest?.updateTitle(lang) ?? lang("软件更新已完成", "Updates completed"))
                    .font(.system(size: 14, weight: .semibold))
                Text(latest?.updateNames ?? lang("这里会显示已更新的软件名称", "Updated package names appear here"))
                    .font(.system(size: 13)).foregroundStyle(colors.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(width: 320, height: 56)
        .background(colors.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(colors.divider, lineWidth: 0.5) }
        .accessibilityIdentifier("settings.notificationPreview")
    }

    private func label(_ icon: String, _ title: String, subtitle: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 20)).frame(width: 26)
                .foregroundStyle(colors.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .medium))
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
                    VStack(spacing: 6) {
                        ThemeSample(mode: choice)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(colors.divider, lineWidth: 0.6) }
                            .shadow(color: .black.opacity(0.09), radius: 3, y: 2)
                            .padding(4)
                            .overlay {
                                RoundedRectangle(cornerRadius: 15)
                                    .strokeBorder(selected ? colors.blue : hovered == choice
                                        ? colors.secondary.opacity(0.42) : .clear, lineWidth: 2)
                            }
                        Text(label(choice)).font(.system(size: 14, weight: selected ? .semibold : .medium))
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(colors.action).opacity(selected ? 1 : 0).frame(height: 14)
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

// Small diagrams of the sidebar and workspace. Both halves share one coordinate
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
        let palette = Palette(dark: dark, highContrast: false)
        let w = size.width, h = size.height
        func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                   _ radius: CGFloat, _ color: Color) {
            let rect = CGRect(x: x * w, y: y * h, width: width * w, height: height * h)
            context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
        }
        block(0, 0, 1, 1, 0, palette.background)
        block(0, 0, 0.29, 1, 0, palette.sidebar)
        block(0.29, 0, 0.006, 1, 0, palette.divider)
        for (index, color) in [Color.red, Color.orange, Color.green].enumerated() {
            block(0.048 + CGFloat(index) * 0.077, 0.08, 0.047, 0.047 * w / h, 8, color)
        }
        for index in 0..<4 {
            let y = 0.29 + CGFloat(index) * 0.165
            if index < 3 {
                block(0.06, y, 0.16, 0.074, 4, palette.secondary.opacity(0.35))
            }
            block(0.36, y, index == 3 ? 0.25 : 0.56, 0.074, 4, palette.secondary.opacity(0.27))
        }
    }
}

private struct LanguageChoices: View {
    @Environment(\.language) private var lang
    @Binding var selection: Language

    private func label(_ item: Language) -> String {
        switch item {
        case .system: lang("跟随系统", "System")
        case .zh: "简体中文"
        case .en: "English"
        }
    }

    var body: some View {
        Menu {
            ForEach(Language.allCases, id: \.self) { item in
                Button { selection = item } label: {
                    if item == selection { Label(label(item), systemImage: "checkmark") }
                    else { Text(label(item)) }
                }
                .accessibilityIdentifier("settings.language." + item.rawValue)
            }
        } label: {
            Text(label(selection))
        }
        .frame(width: 174)
        .controlSize(.large)
        .accessibilityIdentifier("settings.language")
        .accessibilityLabel(lang("界面语言", "Language"))
        .accessibilityValue(label(selection))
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
            .frame(width: 124, height: 32)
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
