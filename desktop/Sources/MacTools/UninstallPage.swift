import SwiftUI

extension InstalledApp {
    func matchesIdentity(of app: InstalledApp) -> Bool {
        id == app.id && path == app.path && bundleID == app.bundleID
            && name == app.name && version == app.version && store == app.store
    }
}

enum AppSort: String, CaseIterable {
    case name, size

    func precedes(_ lhs: InstalledApp, _ rhs: InstalledApp) -> Bool {
        if self == .size, lhs.size != rhs.size { return (lhs.size ?? -1) > (rhs.size ?? -1) }
        let compare = lhs.name.localizedStandardCompare(rhs.name)
        return compare == .orderedSame ? lhs.path < rhs.path : compare == .orderedAscending
    }
}

enum ResidualGroup: String, CaseIterable, Identifiable {
    case cache, log, preferences, data, other
    var id: String { rawValue }

    func title(_ lang: Language) -> String {
        switch self {
        case .cache: lang("缓存", "Caches")
        case .log: lang("日志", "Logs")
        case .preferences: lang("偏好设置", "Preferences")
        case .data: lang("个人数据", "Personal data")
        case .other: lang("其他文件", "Other files")
        }
    }

    var symbol: String {
        switch self {
        case .cache: "square.3.layers.3d"
        case .log: "doc.text"
        case .preferences: "slider.horizontal.3"
        case .data: "person.crop.circle"
        case .other: "folder"
        }
    }
}

struct ResidualSelection {
    let preview: UninstallPreview
    private let candidates: [Residual]
    private(set) var paths: Set<String>

    init(_ preview: UninstallPreview) {
        self.preview = preview
        let excluded = Set(preview.skipped ?? [])
        candidates = preview.leftovers.filter { !excluded.contains($0.path) }
        paths = Set(candidates.filter { $0.selected && !$0.personal }.map(\.path))
    }

    func items(_ group: ResidualGroup) -> [Residual] {
        candidates.filter { (ResidualGroup(rawValue: $0.kind) ?? .other) == group }
    }

    var chosen: [Residual] { candidates.filter { paths.contains($0.path) } }
    var size: Int64? { Metric.sum([preview.app.size] + chosen.map(\.size)) }

    mutating func set(_ items: [Residual], _ selected: Bool) {
        let values = Set(items.map(\.path)).intersection(candidates.map(\.path))
        if selected { paths.formUnion(values) } else { paths.subtract(values) }
    }
}

struct UninstallPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.workspace) private var workspace
    @ViewState private var applications: [InstalledApp]?
    @ViewState private var error: String?
    @ViewState private var query = ""
    @ViewState private var sort: AppSort = .name
    @ViewState private var selected: InstalledApp?
    @ViewState private var appLoading = false
    @ViewState private var extended = false

    private var filtered: [InstalledApp] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (applications ?? []).filter {
            term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
                || $0.bundleID.localizedCaseInsensitiveContains(term)
                || $0.path.localizedCaseInsensitiveContains(term)
        }.sorted(by: sort.precedes)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar(title: lang("应用卸载", "Uninstall apps"), canRefresh: !appLoading) {
                Spacer(minLength: 0)
                ScanScopeToggle(extended: $extended, title: lang("扫描残留", "Scan leftovers"),
                                detail: lang("默认只检查本机应用本体。开启后会查找其他安装副本和残留，macOS 可能请求访问外接卷或其他应用的数据。",
                                             "By default only the local app bundle is checked. Looking for other copies and leftovers may prompt for access to external volumes or app data."))
                    .disabled(appLoading)
                let compact = workspace.compact || model.updating
                SearchField(lang("搜索应用", "Search applications"), query: $query, id: "app.search", compact: compact)
                    .frame(width: compact ? 34 : min(248, workspace.width * 0.28))
                    .disabled(appLoading)
            }
            if let error {
                Placeholder(title: lang("无法列出应用", "Cannot list applications"), symbol: "exclamationmark.triangle",
                            detail: error, retry: model.reload)
            } else if let apps = applications {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        list(filtered)
                            .frame(width: max(275, proxy.size.width * 0.35))
                            .disabled(appLoading)
                        Rule(vertical: true).padding(.bottom, 12)
                        Group {
                            if let selected {
                                UninstallDetail(app: selected, extended: extended, planning: $appLoading) { self.selected = nil }
                                    .id(selected.id)
                            } else {
                                Placeholder(title: apps.isEmpty ? lang("暂无可卸载的应用", "No removable apps") :
                                                lang("选择应用查看卸载内容", "Select an app to review its files"),
                                            symbol: "square.grid.2x2")
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                Placeholder(title: lang("正在查找应用", "Finding applications"))
            }
        }
        .task(id: [model.refresh, extended ? 1 : 0]) {
            error = nil
            applications = nil
            appLoading = false
            let bridge = Bridge(language: lang.rawValue)
            defer { bridge.cancel() }
            do {
                let apps = try await bridge.request(extended ? ["apps", "--extended"] : ["apps"], as: [InstalledApp].self)
                guard !Task.isCancelled else { return }
                applications = apps
                selected = apps.first { $0.id == selected?.id }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onChange(of: query) {
            if !appLoading, let selected, !filtered.contains(selected) { self.selected = nil }
        }
    }

    private func list(_ apps: [InstalledApp]) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(extended ? lang("全部应用", "All apps") : lang("本机应用", "Local apps")).font(.system(size: 18, weight: .semibold))
                Text(String(apps.count)).foregroundStyle(colors.secondary)
                Spacer(minLength: 2)
                Picker(lang("排序", "Sort"), selection: $sort) {
                    Text(lang("按名称", "Name")).tag(AppSort.name)
                    Text(lang("按大小", "Size")).tag(AppSort.size)
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("app.sort")
            }
            .padding(.horizontal, 10)
            .frame(height: 45)
            if apps.isEmpty {
                Placeholder(title: lang("未找到匹配项", "No matches"), symbol: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(apps) { app in
                            let active = selected?.id == app.id
                            Button { selected = app } label: {
                                HStack(spacing: 10) {
                                    AppIcon(app: app).frame(width: 42, height: 42)
                                    Text(app.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    Text(Metric.size(app.size)).font(.system(size: 13)).fixedSize()
                                        .foregroundStyle(colors.secondary)
                                }
                                .padding(.horizontal, 11)
                                .frame(height: 54)
                            }
                            .buttonStyle(HoverStyle(selected: active))
                            .overlay(alignment: .bottom) {
                                if !active { Rule().padding(.horizontal, 10) }
                            }
                            .help(app.path)
                            .accessibilityIdentifier("app.row." + app.id)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 11).padding(.bottom, 10)
    }
}

private struct AppIcon: View {
    let app: InstalledApp
    @ViewState private var icon: NSImage?
    private static let cache: NSCache<NSString, NSImage> = {
        let result = NSCache<NSString, NSImage>()
        result.countLimit = 128
        return result
    }()

    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable() }
            else { InitialIcon(name: app.name) }
        }
        .accessibilityHidden(true)
        .task(id: app.id) {
            let key = (app.id + "@" + app.version) as NSString
            if let cached = Self.cache.object(forKey: key) {
                icon = cached
                return
            }
            // Avoid a burst of synchronous Launch Services lookups while
            // navigating. Rows scrolled away before this point do no work.
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, FileManager.default.isReadableFile(atPath: app.path) else { return }
            let image = NSWorkspace.shared.icon(forFile: app.path)
            Self.cache.setObject(image, forKey: key)
            icon = image
        }
    }
}

private struct UninstallDetail: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    let app: InstalledApp
    let extended: Bool
    @Binding var planning: Bool
    let clearSelection: () -> Void
    @ViewState private var session: Bridge?
    @ViewState private var selection: ResidualSelection?
    @ViewState private var error: String?
    @ViewState private var attempt = 0
    @ViewState private var review: ReviewSession?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 15) {
                AppIcon(app: app).frame(width: 85, height: 85)
                VStack(alignment: .leading, spacing: 6) {
                    Text(app.name).font(.system(size: 24, weight: .bold)).lineLimit(1).truncationMode(.middle)
                    Text([app.version, selection?.preview.source ?? ""].filter { !$0.isEmpty }
                        .joined(separator: "   ·   "))
                        .font(.system(size: 14)).foregroundStyle(colors.secondary).lineLimit(1)
                    Text(app.path).font(.system(size: 13)).foregroundStyle(colors.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                .help(app.path)
            }
            if let error {
                PreviewFailure(message: error) { attempt += 1 }
            } else if let selection, let session {
                if !extended {
                    Text(lang("仅卸载应用本体，保留所有残留。", "Only the app will be removed. All leftovers will be kept."))
                        .font(.callout).foregroundStyle(colors.secondary)
                }
                ResidualList(selection: Binding(get: { self.selection ?? selection }, set: { self.selection = $0 }))
                    .disabled(planning)
                Rule()
                HStack {
                    Text(lang("已选 ", "Selected ") + Metric.size(selection.size))
                        .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Button(planning ? lang("正在准备…", "Preparing…") : lang("查看卸载计划", "Review uninstall")) {
                        guard !planning else { return }
                        planning = true
                        Task { await prepare(selection, session) }
                    }
                    .buttonStyle(PrimaryStyle())
                    .disabled(planning || model.updating)
                    .accessibilityIdentifier("app.review")
                }
            } else {
                Placeholder(title: extended ? lang("正在检查残留文件", "Checking leftovers") : lang("正在核验应用", "Checking application"))
            }
        }
        .padding(.horizontal, 23).padding(.top, 22).padding(.bottom, 14)
        .task(id: attempt) {
            error = nil
            selection = nil
            session?.cancel()
            let bridge = Bridge(language: lang.rawValue)
            session = bridge
            do {
                let command = extended ? ["uninstall", "--extended", app.id] : ["uninstall", app.id]
                let data = try await bridge.request(command, as: UninstallPreview.self)
                guard !Task.isCancelled, session === bridge else { return }
                guard data.app.matchesIdentity(of: app) else {
                    throw BridgeError(message: lang("应用已变化，请刷新列表。", "The application changed. Refresh the list."))
                }
                selection = ResidualSelection(data)
            } catch {
                guard !Task.isCancelled, session === bridge else { return }
                bridge.cancel()
                self.error = error.localizedDescription
            }
        }
        .sheet(item: $review) { review in
            ReviewSheet(session: review) { outcome in
                switch outcome {
                case .cancelled: attempt += 1
                case .attempted: model.reload()
                case .terminal: clearSelection()
                }
            }
        }
        .onDisappear {
            if !model.applying { session?.cancel() }
            session = nil
        }
    }

    private func prepare(_ selection: ResidualSelection, _ bridge: Bridge) async {
        let chosen = selection.chosen
        do {
            let plan = try await bridge.send(.choose(chosen.map(\.path)), as: ReviewedPlan.self)
            guard bridge === session else { return }
            let kind = ReviewSession.Kind.uninstall(name: app.name, personal: chosen.contains(where: \.personal))
            review = ReviewSession(kind, plan: plan, owner: bridge)
        } catch {
            guard bridge === session else { return }
            bridge.cancel()
            self.error = error.localizedDescription
        }
        planning = false
    }
}

private struct PreviewFailure: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @ViewState private var expanded = false
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(lang("无法生成卸载计划", "Unable to preview")).font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(colors.orange)
            }
            Text(verbatim: String(message.prefix { !$0.isNewline }))
                .foregroundStyle(colors.secondary)
                .lineLimit(3)
                .textSelection(.enabled)
            Text(lang("尚未卸载任何文件。可重试，或刷新应用列表后重新选择。",
                      "Nothing was removed. Retry or refresh the list and select the app again."))
                .font(.callout).foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button {
                    expanded.toggle()
                } label: {
                    Label(lang("错误详情", "Error details"), systemImage: expanded ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("app.error.detail")
                Spacer()
                Button(lang("重试", "Retry"), action: retry)
                    .buttonStyle(PrimaryStyle())
                    .accessibilityIdentifier("app.retry")
            }
            if expanded {
                OutputText(value: message)
                    .background(colors.background, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 6)
    }
}

private struct ResidualList: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @Binding var selection: ResidualSelection
    @ViewState private var expanded: Set<ResidualGroup> = []
    @ViewState private var showSkipped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(lang("应用与残留", "App and leftovers")).font(.system(size: 18, weight: .semibold))
                // Keep every selectable row in the same slot after a click.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Toggle(lang("应用本体", "Application"), isOn: .constant(true))
                            .labelsHidden().disabled(true)
                        Text(lang("应用本体", "Application"))
                        Spacer()
                        size(selection.preview.app.size)
                        Color.clear.frame(width: 10)
                    }
                    .frame(height: 43)
                    ForEach([ResidualGroup.cache, .log, .other]) { group in
                        let items = selection.items(group)
                        if !items.isEmpty {
                            Rule().padding(.leading, 28)
                            row(group, items)
                        }
                    }
                }
                .padding(.horizontal, 15)
                .background(colors.grouped, in: RoundedRectangle(cornerRadius: 11))
                let sensitive = [ResidualGroup.preferences, .data].filter { !selection.items($0).isEmpty }
                if !sensitive.isEmpty {
                    Text(lang("偏好和个人数据", "Preferences and personal data"))
                        .font(.system(size: 18, weight: .semibold)).padding(.top, 9)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sensitive) { group in
                            if group != sensitive.first { Rule().padding(.leading, 28) }
                            row(group, selection.items(group))
                        }
                    }
                    .padding(.horizontal, 15)
                    .background(colors.grouped, in: RoundedRectangle(cornerRadius: 11))
                    Text(lang("只移除勾选项。建议保留个人数据。", "Only checked items will be removed. Consider keeping personal data."))
                        .font(.system(size: 13)).foregroundStyle(colors.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let skipped = selection.preview.skipped, !skipped.isEmpty {
                    excludedPaths(skipped)
                }
                if selection.preview.requiresAdmin {
                    Text(lang("此应用需要管理员授权，请在终端使用 ma remove。",
                              "This app requires authorization. Use ma remove in Terminal."))
                        .font(.system(size: 13))
                        .foregroundStyle(colors.secondary).padding(.vertical, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? nil : DesktopMotion.slide, value: expanded)
            .animation(reduceMotion ? nil : DesktopMotion.slide, value: showSkipped)
        }
    }

    private func excludedPaths(_ paths: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showSkipped.toggle()
            } label: {
                HStack {
                    Image(systemName: "lock.shield").frame(width: 24).foregroundStyle(colors.orange)
                    Text(lang("保留 \(paths.count) 项", "Keeping \(paths.count)"))
                    Image(systemName: showSkipped ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(colors.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("app.skipped")
            Text(lang("无法核验这些路径，已从卸载计划中排除。",
                      "These paths could not be verified and will not be removed."))
                .font(.callout).foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 32)
            if showSkipped {
                ForEach(paths, id: \.self) { path in
                    Text(verbatim: path)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 32)
                }
            }
        }
        .padding(.vertical, 12)
    }

    private func row(_ group: ResidualGroup, _ items: [Residual]) -> some View {
        let open = expanded.contains(group)
        let count = items.filter { selection.paths.contains($0.path) }.count
        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                Toggle(group.title(lang), isOn: Binding(
                    get: { count == items.count }, set: { selection.set(items, $0) }
                ))
                .labelsHidden().accessibilityIdentifier("app.kind." + group.id)
                Button {
                    if open { expanded.remove(group) } else { expanded.insert(group) }
                } label: {
                    HStack(spacing: 12) {
                        Text(group.title(lang))
                        if items.count > 1 {
                            Text("\(count)/\(items.count)").font(.system(size: 12)).foregroundStyle(colors.secondary)
                        }
                        Spacer(minLength: 0)
                        size(Metric.sum(items.map(\.size)))
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .medium)).frame(width: 10).foregroundStyle(colors.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("app.expand." + group.id)
            }
            .frame(height: 43)
            if open {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Toggle(item.path, isOn: Binding(get: { selection.paths.contains(item.path) },
                                                        set: { selection.set([item], $0) }))
                            .labelsHidden()
                            .accessibilityIdentifier("app.path." + item.path)
                        Text(verbatim: item.path).font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        size(item.size)
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func size(_ bytes: Int64?) -> some View {
        Text(Metric.size(bytes)).font(.system(size: 14)).frame(width: 82, alignment: .trailing)
    }
}
