import SwiftUI

@MainActor @Observable
final class DesktopModel {
    let preferences: Preferences
    let monitor = MonitorModel()
    private(set) var page: Page
    private(set) var refresh = 0
    var language: Language { preferences.language.resolved() }
    var applying = false
    var lastUpdate: ReviewSession?
    var updateNotice: UUID?
    var showUpdateDetails = false
    var updateRevision = 0
    var updating: Bool { lastUpdate?.executing == true }
    var busy: Bool { applying || updating }
    var terminalError: String?
    var updates: [SoftwareUpdate]?
    var lastCheck: ActionResult?
    var scannedSize: Int64?

    init(defaults: UserDefaults = .standard, arguments: [String] = CommandLine.arguments) {
        preferences = Preferences(defaults: defaults, arguments: arguments)
        page = arguments.value(after: "--page").flatMap(Page.init) ?? .dashboard
    }

    func navigate(to destination: Page) {
        guard !applying, page != destination else { return }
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
        guard !updating else {
            terminalError = language("请等软件更新完成后再使用高级工具。", "Wait for the update to finish before using advanced tools.")
            return
        }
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

enum DesktopMotion {
    static let slide = Animation.timingCurve(0.22, 0.74, 0.28, 1, duration: 0.22)
    static let appearance = Animation.timingCurve(0.28, 0.10, 0.52, 1, duration: 0.24)
}

struct DesktopView: View {
    @Bindable var model: DesktopModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: DesktopModel) {
        self.model = model
    }

    var body: some View {
        layout
            .frame(minWidth: 920, minHeight: 620)
            .ignoresSafeArea(.container, edges: .top)
            .modifier(ThemeTransition(progress: scheme == .dark ? 1 : 0))
            .animation(reduceMotion ? nil : DesktopMotion.appearance, value: scheme)
            .preventWindowClose(model.busy)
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
            WindowControls(model: model, darkTarget: scheme == .dark)
                .disabled(model.applying)
            HStack(spacing: 0) {
                NavigationRail(model: model)
                    .disabled(model.applying)
                // Swap live views immediately. Animating only the incoming
                // content never keeps a previous page or its actions alive.
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? nil : model.page) {
                        [reduceMotion] content, progress in
                        let amount = reduceMotion ? 0 : progress
                        content.offset(y: 4 * amount)
                    } keyframes: { _ in
                        MoveKeyframe(1.0)
                        LinearKeyframe(0.0, duration: 0.16, timingCurve: .easeOut)
                    }
                    .padding(.trailing, 20)
            }
            .padding(.bottom, 20)
        }
        .font(.system(size: 15))
        .overlay(alignment: .topTrailing) {
            if let job = model.lastUpdate, job.id == model.updateNotice, !model.showUpdateDetails {
                UpdateBanner(model: model, job: job)
                    .padding(.top, 58).padding(.trailing, 20)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -6)))
                    .id(job.id)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.updateNotice)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering: Page?

    var body: some View {
        GeometryReader { proxy in
            let count = CGFloat(Page.allCases.count)
            let spacing: CGFloat = 6
            let height = min(74, max(0, proxy.size.height / count - spacing))
            let position = CGFloat(Page.allCases.firstIndex(of: model.page) ?? 0)
            let top = model.page == .settings ? proxy.size.height - height : position * (height + spacing)
            VStack(spacing: spacing) {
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
                        .background(hovering == page && !selected ? colors.hover : .clear,
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .animation(reduceMotion ? nil : DesktopMotion.slide, value: selected)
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
            .background(alignment: .top) {
                // One persistent shape can change direction without stacking
                // outgoing highlights, including a jump to the pinned Settings.
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(colors.selection)
                    .frame(height: height)
                    .shadow(color: colors.dark ? .clear : .black.opacity(0.05), radius: 3, y: 2)
                    .offset(y: top)
                    .animation(reduceMotion ? nil : DesktopMotion.slide, value: model.page)
                    .allowsHitTesting(false)
            }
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

    @ViewState private var help = false
    let darkTarget: Bool
    private let modeWidth: CGFloat = 33
    private let modeGap: CGFloat = 1

    var body: some View {
        let refreshable = model.page != .settings
        HStack(spacing: 10) {
            Spacer()
            if let job = model.lastUpdate {
                UpdateControl(model: model, job: job)
            }
            HStack(spacing: modeGap) {
                mode(.light, symbol: "sun.max", label: lang("浅色", "Light"))
                mode(.dark, symbol: "moon", label: lang("深色", "Dark"))
            }
            .background(alignment: .leading) {
                Capsule()
                    .fill(colors.dark ? Color(white: 0.36) : colors.card)
                    .frame(width: modeWidth)
                    .offset(x: darkTarget ? modeWidth + modeGap : 0)
                    .animation(reduceMotion ? nil : DesktopMotion.appearance, value: darkTarget)
                    .allowsHitTesting(false)
            }
            .padding(3)
            .background(colors.highlight, in: Capsule())
            if refreshable {
                IconButton(lang("刷新", "Refresh"), "arrow.clockwise") { model.reload() }
                    .keyboardShortcut("r", modifiers: .command)
                    .accessibilityIdentifier("toolbar.refresh")
                    .transition(.opacity)
            }
            Menu {
                Button(lang("外观跟随系统", "Use system appearance")) { model.preferences.appearance = .system }
                    .accessibilityIdentifier("appearance.system")
                Button(lang("设置…", "Settings…")) { model.navigate(to: .settings) }
                Divider()
                Button(lang("使用指南", "Getting started")) { help = true }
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
        .animation(reduceMotion ? nil : DesktopMotion.slide, value: refreshable)
        .padding(.trailing, 20)
        .frame(height: 65)
        .sheet(isPresented: $help) { GettingStarted() }
    }

    private func mode(_ mode: Appearance, symbol: String, label: String) -> some View {
        let selected = (mode == .dark) == colors.dark
        return Button {
            model.preferences.appearance = mode
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: modeWidth, height: 28)
                .foregroundStyle(selected ? colors.text : colors.secondary)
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
