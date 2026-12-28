import SwiftUI

@MainActor @Observable
final class DesktopModel {
    let preferences: Preferences
    let monitor = MonitorModel()
    private(set) var page: Page
    private(set) var refresh = 0
    var language: Language { preferences.language.resolved() }
    var applying = false
    let queue: UpdateQueue
    var lastUpdate: UpdateBatch? { queue.current ?? queue.recent.first }
    var updating: Bool { queue.current != nil }
    var busy: Bool { applying || updating }
    var terminalError: String?
    var updates: [SoftwareUpdate]?
    var lastCheck: ActionResult?
    var lastCheckDate: Date?
    var showSidebar: Bool?
    var scannedSize: Int64?

    init(defaults: UserDefaults = .standard, arguments: [String] = CommandLine.arguments, queue: UpdateQueue = UpdateQueue()) {
        self.queue = queue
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
            .onChange(of: model.queue.revision) { model.updates = nil }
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
        GeometryReader { proxy in
            let shown = model.showSidebar ?? (proxy.size.width >= 960)
            let width = min(226, max(182, (proxy.size.width * 0.191).rounded()))
            HStack(spacing: 0) {
                NavigationRail(model: model)
                    .frame(width: width)
                    .overlay(alignment: .trailing) { Rule(vertical: true) }
                    .frame(width: shown ? width : 0, alignment: .leading)
                    .clipped()
                    .accessibilityHidden(!shown)
                    .disabled(model.applying)
                // Animate only the incoming page. Do not keep old actions or
                // background scans alive while switching workspaces.
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.workspace, Workspace(width: proxy.size.width - (shown ? width : 0),
                                                       sidebar: shown, compact: proxy.size.width < 1010))
                    .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? nil : model.page) {
                        [reduceMotion] content, progress in
                        content.offset(y: reduceMotion ? 0 : 4 * progress)
                    } keyframes: { _ in
                        MoveKeyframe(1.0)
                        LinearKeyframe(0.0, duration: 0.16, timingCurve: .easeOut)
                    }
            }
            .animation(reduceMotion ? nil : DesktopMotion.slide, value: shown)
        }
        .font(.system(size: 15))
        .overlay(alignment: .topTrailing) {
            if let job = model.queue.recent.first, job.id == model.queue.notice, !model.queue.showDetails {
                UpdateBanner(model: model, job: job)
                    .padding(.top, 58).padding(.trailing, 20)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -6)))
                    .id(job.id)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.queue.notice)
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

struct Workspace: EnvironmentKey, Sendable {
    let width: CGFloat
    let sidebar: Bool
    let compact: Bool
    static let defaultValue = Workspace(width: 890, sidebar: true, compact: false)
}

extension EnvironmentValues {
    var workspace: Workspace {
        get { self[Workspace.self] }
        set { self[Workspace.self] = newValue }
    }
}

private struct NavigationRail: View {
    let model: DesktopModel
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.controlActiveState) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering: Page?
    @ViewState private var help = false
    @Namespace private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Spacer()
                more
            }
            .frame(height: 54)
            ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, page in
                switch page {
                case .software:
                    Text(lang("管理", "Manage"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(colors.secondary)
                        .padding(.leading, 12).padding(.top, 19).padding(.bottom, 2)
                case .tools:
                    Color.clear.frame(height: 12)
                case .settings:
                    Spacer(minLength: 0)
                default:
                    EmptyView()
                }
                row(page, shortcut: index + 1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 20)
        .background(colors.sidebar)
        .sheet(isPresented: $help) { GettingStarted() }
    }

    private func row(_ page: Page, shortcut: Int) -> some View {
        let selected = model.page == page
        return HStack(spacing: 0) {
            Button {
                model.navigate(to: page)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: page.symbol)
                        .font(.system(size: 17, weight: .medium)).frame(width: 21)
                    Text(page.title(lang)).font(.system(size: 15, weight: selected ? .semibold : .medium))
                        .minimumScaleFactor(0.88)
                    Spacer(minLength: 0)
                    if page == .software, let count = model.updates?.count, count > 0 {
                        Text(String(count)).fontWeight(.semibold).monospacedDigit().foregroundStyle(colors.secondary)
                    }
                }
                .foregroundStyle(selected && active != .inactive ? colors.navText : colors.text)
                .lineLimit(1)
                .padding(.leading, 12)
                .padding(.trailing, page == .settings ? 3 : 12)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(KeyEquivalent(Character(String(shortcut))), modifiers: .command)
            .accessibilityIdentifier("nav." + page.id)
            .accessibilityLabel(page.title(lang))
            .accessibilityAddTraits(selected ? .isSelected : [])
            if page == .settings {
                appearance.padding(.trailing, 10)
            }
        }
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active == .inactive ? colors.viewed : colors.selection)
                    .matchedGeometryEffect(id: "page", in: highlight)
                    .allowsHitTesting(false)
            } else if hovering == page {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(colors.hover)
            }
        }
        .onHover { hovering = $0 ? page : nil }
        .animation(reduceMotion ? nil : DesktopMotion.slide, value: model.page)
    }

    private var appearance: some View {
        let target: Appearance = colors.dark ? .light : .dark
        let label = colors.dark ? lang("切换到浅色", "Switch to Light") : lang("切换到深色", "Switch to Dark")
        return Button {
            model.preferences.appearance = target
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 16))
                .foregroundStyle(colors.secondary)
                .frame(width: 38, height: 22, alignment: colors.dark ? .leading : .trailing)
                .padding(.horizontal, 3)
                .background(colors.background, in: Capsule())
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(colors.divider) }
                .clipShape(Capsule())
                .animation(reduceMotion ? nil : DesktopMotion.appearance, value: colors.dark)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("appearance." + target.rawValue)
    }

    private var more: some View {
        Menu {
            Button(lang("隐藏侧栏", "Hide sidebar")) { model.showSidebar = false }
            Button(lang("外观跟随系统", "Use system appearance")) { model.preferences.appearance = .system }
                .accessibilityIdentifier("appearance.system")
            Button(lang("设置…", "Settings…")) { model.navigate(to: .settings) }
            Divider()
            Button(lang("使用指南", "Getting started")) { help = true }
            Button(lang("关于 MacTools", "About MacTools")) {
                NSApplication.shared.orderFrontStandardAboutPanel(nil)
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 16))
                .foregroundStyle(colors.secondary).frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("toolbar.more")
        .accessibilityLabel(lang("更多选项", "More options"))
    }
}

struct PageToolbar<Controls: View>: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.workspace) private var workspace
    let title: String
    var symbol: String?
    var refresh = true
    var canRefresh = true
    @ViewBuilder var controls: Controls

    var body: some View {
        HStack(spacing: 10) {
            if !workspace.sidebar {
                IconButton(lang("显示侧栏", "Show sidebar"), "sidebar.left") { model.showSidebar = true }
                    .accessibilityIdentifier("toolbar.sidebar")
            }
            if let symbol {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(.secondary)
            }
            Text(title).font(.system(size: 21, weight: .bold))
                .lineLimit(1).accessibilityAddTraits(.isHeader)
            controls
            if let job = model.lastUpdate {
                UpdateControl(model: model, job: job)
            }
            if refresh {
                IconButton(lang("刷新", "Refresh"), "arrow.clockwise") { model.reload() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!canRefresh)
                    .accessibilityIdentifier("toolbar.refresh")
            }
        }
        .padding(.leading, workspace.sidebar ? 26 : 80)
        .padding(.trailing, 16)
        .frame(height: 56)
        .disabled(model.applying)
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
