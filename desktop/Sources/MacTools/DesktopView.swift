import SwiftUI

@MainActor @Observable
final class DesktopModel {
    let preferences: Preferences
    let monitor = MonitorModel()
    private(set) var page: Page
    private(set) var refresh = 0
    var language: Language { preferences.language.resolved() }
    var applying = false
    var terminalError: String?
    var updates: [SoftwareUpdate]?
    var lastCheck: ActionResult?
    var scannedSize: Int64?

    init(defaults: UserDefaults = .standard, arguments: [String] = CommandLine.arguments) {
        preferences = Preferences(defaults: defaults, arguments: arguments)
        page = arguments.value(after: "--page").flatMap(Page.init) ?? .dashboard
    }

    func navigate(to destination: Page) {
        guard !applying else { return }
        page = destination
    }

    func reload() {
        guard !applying else { return }
        if page == .monitor { monitor.paused = false }
        refresh += 1
    }

    func invalidateInventory() {
        updates = nil
        scannedSize = nil
        lastCheck = nil
    }

    func terminal(_ arguments: [String]) {
        do {
            try Bridge.openTerminal(arguments) { [weak self] message in
                self?.terminalError = message
            }
            if let action = arguments.first, ["install", "update", "remove", "clean", "optimize", "ai", "mirror"].contains(action) {
                invalidateInventory()
            }
        } catch {
            terminalError = error.localizedDescription
        }
    }

    var live: Bool { page == .dashboard || page == .monitor }
}

struct DesktopView: View {
    @Bindable var model: DesktopModel
    @Environment(\.palette) private var colors

    init(model: DesktopModel) {
        self.model = model
    }

    var body: some View {
        layout
            .frame(minWidth: 920, minHeight: 620)
            .background(colors.background.ignoresSafeArea())
            .ignoresSafeArea(.container, edges: .top)
            .preventWindowClose(model.applying)
            .task(id: model.monitor.key(for: model)) {
                await model.monitor.observe(for: model)
            }
            .onChange(of: model.language) {
                model.lastCheck = nil
            }
            .alert(model.language("无法打开终端", "Cannot open Terminal"), isPresented: Binding(
                get: { model.terminalError != nil }, set: { if !$0 { model.terminalError = nil } }
            )) {
                Button(model.language("好", "OK"), role: .cancel) {}
            } message: {
                Text(model.terminalError ?? "")
            }
            .environment(model)
            .environment(\.language, model.language)
            .environment(\.locale, model.language.locale)
            .preferredColorScheme(model.preferences.appearance.scheme)
    }

    private var layout: some View {
        VStack(spacing: 0) {
            WindowControls(model: model)
                .disabled(model.applying)
            HStack(spacing: 0) {
                NavigationRail(model: model)
                    .disabled(model.applying)
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.trailing, 20)
            }
            .padding(.bottom, 20)
        }
        .font(.system(size: 15))
        .foregroundStyle(colors.text)
        .tint(colors.action)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .dashboard: Dashboard()
        case .monitor: MonitorPage()
        case .uninstall: UninstallPage()
        case .clean: CleanPage()
        case .software: SoftwarePage()
        case .tools: ToolsPage()
        case .settings: SettingsPage()
        }
    }
}

private struct NavigationRail: View {
    let model: DesktopModel
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var hovering: Page?

    var body: some View {
        GeometryReader { proxy in
            let height = min(74, (proxy.size.height - 42) / 7)
            VStack(spacing: 6) {
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    if page == .settings { Spacer(minLength: 0) }
                    let selected = model.page == page
                    Button {
                        model.navigate(to: page)
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: page.symbol)
                                .font(.system(size: 22, weight: .medium))
                                .frame(height: 24)
                            Text(page.title(lang))
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .foregroundStyle(selected ? colors.text : colors.secondary)
                        .background {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(selected ? colors.selection : (hovering == page ? colors.hover : .clear))
                                .shadow(color: selected && !colors.dark ? .black.opacity(0.05) : .clear,
                                        radius: 3, y: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    .onHover { hovering = $0 ? page : nil }
                    .accessibilityIdentifier("nav." + page.id)
                    .accessibilityLabel(page.title(lang))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .frame(height: proxy.size.height)
            .padding(.horizontal, 15)
        }
        .frame(width: 111)
    }
}

private struct WindowControls: View {
    let model: DesktopModel
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Spacer()
            HStack(spacing: 1) {
                mode(.light, symbol: "sun.max", label: lang("浅色", "Light"))
                mode(.dark, symbol: "moon", label: lang("深色", "Dark"))
            }
            .padding(3)
            .background(colors.highlight, in: Capsule())
            if model.page != .settings {
                IconButton(lang("刷新", "Refresh"), "arrow.clockwise") { model.reload() }
                    .keyboardShortcut("r", modifiers: .command)
                    .accessibilityIdentifier("toolbar.refresh")
            }
            Menu {
                Button(lang("外观跟随系统", "Use system appearance")) { model.preferences.appearance = .system }
                    .accessibilityIdentifier("appearance.system")
                Button(lang("设置…", "Settings…")) { model.navigate(to: .settings) }
                Divider()
                Button(lang("在终端查看帮助", "Show help in Terminal")) { model.terminal(["--help"]) }
                Button(lang("关于 MacTools", "About MacTools")) {
                    NSApplication.shared.orderFrontStandardAboutPanel(nil)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(colors.secondary).frame(width: 32, height: 32)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("toolbar.more")
            .accessibilityLabel(lang("更多选项", "More options"))
        }
        .padding(.trailing, 20)
        .frame(height: 65)
    }

    private func mode(_ mode: Appearance, symbol: String, label: String) -> some View {
        let selected = (mode == .dark) == colors.dark
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                model.preferences.appearance = mode
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 33, height: 28)
                .foregroundStyle(selected ? colors.text : colors.secondary)
                .background(selected ? (colors.dark ? Color(white: 0.36) : colors.card) : .clear,
                            in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("appearance." + mode.rawValue)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(label)
    }
}

private extension View {
    @ViewBuilder func preventWindowClose(_ locked: Bool) -> some View {
        if #available(macOS 15, *) {
            windowDismissBehavior(locked ? .disabled : .automatic)
        } else {
            background(WindowCloseControl(locked: locked))
        }
    }
}

// macOS 14 predates SwiftUI's windowDismissBehavior. Disallow both a
// close-button click and the equivalent Window menu command while applying.
private struct WindowCloseControl: NSViewRepresentable {
    let locked: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        guard let window = view.window else { return }
        if locked { window.styleMask.remove(.closable) }
        else { window.styleMask.insert(.closable) }
    }
}
