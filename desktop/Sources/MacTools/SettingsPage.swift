import SwiftUI

struct SettingsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    var body: some View {
        @Bindable var preferences = model.preferences
        VStack(alignment: .leading, spacing: 18) {
            Heading(lang("设置", "Settings")) {}
            VStack(spacing: 0) {
                setting("circle.lefthalf.filled", lang("外观", "Appearance")) {
                    Picker(lang("外观", "Appearance"), selection: $preferences.appearance) {
                        Text(lang("跟随系统", "System")).tag(Appearance.system)
                        Text(lang("浅色", "Light")).tag(Appearance.light)
                        Text(lang("深色", "Dark")).tag(Appearance.dark)
                    }
                    .accessibilityIdentifier("settings.appearance")
                }
                Rule()
                setting("globe", lang("界面语言", "Language")) {
                    Picker(lang("界面语言", "Language"), selection: $preferences.language) {
                        Text(lang("跟随系统", "System")).tag(Language.system)
                        Text("简体中文").tag(Language.zh)
                        Text("English").tag(Language.en)
                    }
                    .accessibilityIdentifier("settings.language")
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 24)
            .panelCard()
            VStack(alignment: .leading, spacing: 0) {
                setting("clock.arrow.circlepath", lang("监控刷新间隔", "Refresh interval")) {
                    HStack {
                        Spacer()
                        let choices = Set([0.5, 1, 2, 3, 5, 10, 15, 30, 60, preferences.interval]).sorted()
                        Picker(lang("监控刷新间隔", "Refresh interval"), selection: $preferences.interval) {
                            ForEach(choices, id: \.self) { value in
                                Text(preferences.intervalLabel(value)).tag(value)
                            }
                        }
                        .frame(width: 146)
                        .accessibilityIdentifier("settings.interval")
                        Stepper(lang("调整间隔", "Adjust interval"), value: $preferences.interval, in: 0.5...60, step: 0.5)
                            .accessibilityIdentifier("settings.step")
                    }
                }
                Rule()
                Text(lang("仪表盘和实时监控默认每 2 秒刷新一次。桌面设置单独保存，不会修改命令行偏好。",
                          "Overview and Monitor refresh every 2 seconds by default. Desktop preferences are saved separately from the CLI."))
                    .font(.system(size: 14))
                    .foregroundStyle(colors.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 18)
            }
            .padding(.horizontal, 24)
            .panelCard()
            Spacer()
        }
    }

    private func setting<Control: View>(_ icon: String, _ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 22)).frame(width: 26).foregroundStyle(colors.secondary)
            Text(title).font(.system(size: 17, weight: .medium))
            Spacer(minLength: 8)
            control().labelsHidden().frame(width: 350).controlSize(.large)
        }
        .frame(height: 83)
    }
}
