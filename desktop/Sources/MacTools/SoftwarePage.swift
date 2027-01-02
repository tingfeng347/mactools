import SwiftUI

enum PackageAction: String, CaseIterable, Identifiable {
    case update, install, remove
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .update: "arrow.down.circle"
        case .install: "plus.circle"
        case .remove: "shippingbox"
        }
    }
    func title(_ lang: Language) -> String {
        switch self {
        case .update: lang("可用更新", "Updates")
        case .install: lang("安装软件", "Install")
        case .remove: lang("已安装", "Installed")
        }
    }
    func verb(_ lang: Language) -> String {
        switch self {
        case .update: lang("更新", "Update")
        case .install: lang("安装", "Install")
        case .remove: lang("卸载", "Uninstall")
        }
    }
}

extension SoftwareUpdate {
    var searchKey: String {
        let app = appPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? ""
        return (app.isEmpty ? name : name + "|" + app).lowercased().filter { !$0.isWhitespace && !"-_.".contains($0) }
    }
}

struct PackageSelection {
    let rows: [SoftwareUpdate]
    private(set) var ids: Set<String> = []
    var chosen: [SoftwareUpdate] { rows.filter { ids.contains($0.id) } }

    mutating func toggle(_ rows: [SoftwareUpdate]) {
        let values = Set(rows.map(\.id))
        if values.isSubset(of: ids) { ids.subtract(values) } else { ids.formUnion(values) }
    }

    mutating func clear() { ids.removeAll() }
    mutating func remove(_ submitted: Set<String>) { ids.subtract(submitted) }

    func refreshed(with rows: [SoftwareUpdate]) -> PackageSelection {
        let old = Set(chosen)
        var result = PackageSelection(rows: rows)
        result.ids = Set(rows.filter { old.contains($0) }.map(\.id))
        return result
    }
}

struct SoftwarePage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var action = PackageAction.update
    @ViewState private var selection = PackageSelection(rows: [])
    @ViewState private var visible: [SoftwareUpdate] = []
    @ViewState private var query = ""
    @ViewState private var source = ""
    @ViewState private var checking = true
    @ViewState private var error: String?
    @ViewState private var planError: String?
    @ViewState private var pending: Bridge?
    @ViewState private var review: ReviewSession?
    @ViewState private var filterID = 0
    @ViewState private var filtering = false
    @ViewState private var limit = 100
    @ViewState private var onlySelected = false

    @ViewState private var detailVersions: [String: String] = [:]
    @ViewState private var inspected: SoftwareUpdate?
    @ViewState private var showInspector = false
    @ViewState private var checkedAt: Date?
    @Environment(\.workspace) private var workspace

    private var title: String {
        if onlySelected { return lang("已选软件", "Selected") }
        if !query.isEmpty { return lang("搜索结果", "Search results") }
        if action == .install { return lang("可安装软件", "Available packages") }
        return action.title(lang)
    }

    @ViewState private var loadedRevision: Int?
    @ViewState private var loadedAction: PackageAction?
    private var locked: Bool { filtering || pending != nil || model.applying || checking || (model.updating && action == .remove) }
    private var unavailable: Set<String> {
        model.queue.reservedIDs.union(model.queue.completedIDs)
    }
    private var hasFooter: Bool {
        pending != nil || model.updating || !selection.ids.isEmpty || action == .remove
    }

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar(title: lang("软件管理", "Software"), canRefresh: !checking && pending == nil) {
                Spacer(minLength: 0)
                Segments(choices: PackageAction.allCases, selection: $action,
                         label: { $0 == .remove ? $0.title(lang) : $0.verb(lang) },
                         identifier: { "software." + $0.id })
                    .frame(width: lang == .en ? 264 : 238)
                    .disabled(pending != nil)
                Spacer(minLength: 0)
                let compact = workspace.compact || (model.updating && workspace.width < 900)
                SearchField(lang("搜索软件", "Search software"), query: $query, id: "software.search", compact: compact)
                    .frame(width: compact ? 34 : min(226, workspace.width * 0.235))
                    .disabled(pending != nil || onlySelected)
            }
            if action == .install && !visible.isEmpty && !checking && error == nil {
                install
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    controls
                    if let error {
                        VStack(spacing: 12) {
                            Placeholder(title: lang("无法获取软件列表", "Cannot load packages"),
                                        symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
                            if error.contains("brew.sh") {
                                Link(lang("了解如何安装 Homebrew", "How to install Homebrew"),
                                     destination: URL(string: "https://brew.sh/")!)
                            }
                        }
                        .padding(.bottom, 20)
                    } else if checking {
                        Placeholder(title: lang("正在读取 Homebrew 软件列表", "Loading Homebrew packages"))
                    } else if visible.isEmpty {
                        empty
                    } else {
                        results
                    }
                }
                .padding(.horizontal, 20)
            }
            if hasFooter {
                Rule().padding(.horizontal, 18)
                footer.padding(.horizontal, 24)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(reduceMotion ? nil : DesktopMotion.slide, value: hasFooter)
        .onChange(of: action) {
            query = ""
            source = ""
            inspected = nil
            showInspector = false
        }
        .task(id: "\(action.id)-\(model.refresh)-\(model.queue.revision)") {
            let revision = model.queue.revision
            let preserve = loadedAction == action && loadedRevision != revision && action != .remove
            loadedRevision = revision
            loadedAction = action
            await load(preserveSelection: preserve)
        }
        .onChange(of: onlySelected) { requestFilter() }
        .onChange(of: selection.ids) {
            if onlySelected {
                if selection.ids.isEmpty { onlySelected = false }
                requestFilter()
            }
        }
        .onChange(of: query) { requestFilter() }
        .onChange(of: source) { requestFilter() }
        .task(id: filterID) { await filter() }
        .onDisappear { cancel() }
        .sheet(item: $review) { session in
            ReviewSheet(session: session) { outcome in
                if case .attempted = outcome { model.reload() }
            }
        }
        .alert(lang("请重新检查选择", "Check your selection"), isPresented: Binding(
            get: { planError != nil }, set: { if !$0 { planError = nil } }
        )) {
            Button(lang("刷新列表", "Refresh"), action: model.reload)
            Button(lang("关闭", "Close"), role: .cancel) {}
        } message: { Text(planError ?? "") }
    }

    private var controls: some View {
        HStack(spacing: 11) {
            Text(title).font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
                .lineLimit(1).minimumScaleFactor(0.85)
            if !checking && error == nil {
                Text(String(visible.count)).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(colors.secondary)
                if action == .update, !onlySelected, let checkedAt {
                    TimelineView(.periodic(from: checkedAt, by: 60)) { clock in
                        let elapsed = Int(max(0, clock.date.timeIntervalSince(checkedAt)) / 60)
                        Text(elapsed == 0 ? lang("刚刚检查", "Just checked") :
                                lang("\(elapsed) 分钟前检查", "Checked \(elapsed)m ago"))
                            .font(.system(size: 13)).foregroundStyle(colors.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if !onlySelected {
                sourceMenu
                if action == .update {
                    let blocked = unavailable
                    let available = visible.filter { !blocked.contains($0.id) && $0.protectedApp != true }
                    let all = !available.isEmpty && available.allSatisfy { selection.ids.contains($0.id) }
                    let filtered = !query.isEmpty || !source.isEmpty
                    Button(all ? (filtered ? lang("取消全选结果", "Deselect results") : lang("取消全选", "Deselect all"))
                           : (filtered ? lang("全选结果", "Select results") : lang("全选", "Select all"))) {
                        selection.toggle(available)
                    }
                    .buttonStyle(.plain).foregroundStyle(colors.action).fontWeight(.medium)
                    .disabled(available.isEmpty || locked)
                    .accessibilityIdentifier("software.all")
                }
            }
        }
        .lineLimit(1).padding(.horizontal, 6)
        .frame(height: 46).disabled(pending != nil)
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(["", "cask", "formula"], id: \.self) { value in
                let label = value.isEmpty ? lang("全部", "All") : sourceLabel(value)
                Button { source = value } label: {
                    if value == source { Label(label, systemImage: "checkmark") }
                    else { Text(label) }
                }
                .accessibilityIdentifier("software.filter." + value)
            }
        } label: {
            if !source.isEmpty {
                Text(sourceLabel(source)).font(.callout).foregroundStyle(colors.action)
            } else {
                Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(colors.secondary)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityIdentifier("software.filter")
        .accessibilityLabel(lang("按类型筛选", "Filter by type"))
    }

    private func sourceLabel(_ value: String) -> String {
        value == "cask" ? lang("应用", "Apps") : lang("命令行工具", "CLI tools")
    }

    private var empty: some View {
        let matches = !query.isEmpty || !source.isEmpty
        return VStack(spacing: 12) {
            Spacer()
            Image(systemName: matches ? "magnifyingglass" : "checkmark.circle")
                .font(.system(size: 32)).foregroundStyle(colors.secondary)
            Text(matches ? lang("没有找到匹配的软件", "No matching packages") :
                    action == .update ? lang("Homebrew 暂无可用更新", "No Homebrew updates available") :
                    lang("此列表中暂无软件", "No packages here")).font(.headline)
            if matches {
                Button(lang("清除筛选", "Clear filters")) { query = ""; source = "" }
            } else if action == .update {
                Button(lang("重新检查", "Check again")) { model.reload() }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var results: some View {
        let running = model.queue.runningUpdateIDs
        let reserved = model.queue.reservedIDs
        let completed = model.queue.completedIDs
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(["cask", "formula"], id: \.self) { kind in
                    let group = visible.filter { $0.source == kind }
                    if !group.isEmpty {
                        Text(sourceLabel(kind))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(colors.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.leading, 6).frame(height: 32)
                        ForEach(group) { row in
                            let state: String? = row.protectedApp == true ? lang("请先退出 MacTools", "Quit MacTools first") :
                                action != .update ? nil :
                                running.contains(row.id) ? lang("更新中", "Updating") :
                                reserved.contains(row.id) ? lang("排队中", "Queued") :
                                completed.contains(row.id) ? lang("已完成", "Completed") : nil
                            PackageRow(row: row, action: action, selected: selection.ids.contains(row.id),
                                       status: state) {
                                selection.toggle([row])
                            } single: {
                                prepare([row])
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .id(filterID)
        .disabled(locked)
    }

    private var install: some View {
        let compact = workspace.compact
        let showingDetail = inspected != nil && (!compact || showInspector)
        let running = model.queue.runningUpdateIDs
        let reserved = model.queue.reservedIDs
        let completed = model.queue.completedIDs
        let status: (SoftwareUpdate) -> String? = { row in
            row.protectedApp == true ? lang("请先退出 MacTools", "Quit MacTools first") :
                running.contains(row.id) ? lang("安装中", "Installing") :
                reserved.contains(row.id) ? lang("等待安装", "Waiting") :
                completed.contains(row.id) ? lang("已安装", "Installed") : nil
        }
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                controls
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible.prefix(limit)) { row in
                            InstallRow(row: row, viewing: inspected?.id == row.id, added: selection.ids.contains(row.id),
                                       status: status(row), locked: locked) {
                                inspected = row
                                showInspector = true
                            } install: { prepare([row]) }
                        }
                        if visible.count > limit {
                            Button(lang("显示更多", "Show more")) { limit += 100 }
                                .buttonStyle(.borderless).padding(10)
                        }
                    }
                }
                .id(filterID)
                .disabled(filtering || pending != nil)
            }
            .padding(.leading, 18).padding(.trailing, 12)
            .frame(width: compact ? workspace.width : max(294, workspace.width * 0.38))
            .frame(width: compact && showingDetail ? 0 : nil, alignment: .leading)
            .clipped()
            .allowsHitTesting(!(compact && showingDetail))
            .accessibilityHidden(compact && showingDetail)
            if !compact { Rule(vertical: true).padding(.bottom, 12) }
            if showingDetail, let row = inspected {
                InstallInspector(row: row, added: selection.ids.contains(row.id), status: status(row),
                                 compact: compact, locked: locked, onVersion: { version in
                    if !selection.ids.contains(row.id) { detailVersions[row.id] = version }
                }) {
                    showInspector = false
                } single: {
                    prepare([row])
                } add: {
                    selection.toggle([row])
                }
                .id(row.id)
            } else if !compact {
                Placeholder(title: lang("选择软件查看详情", "Select a package to view details"),
                            symbol: "cube")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if model.updating, selection.ids.isEmpty, let job = model.lastUpdate {
                Text(verbatim: job.updateNames).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(colors.secondary).help(job.updateNames)
                Spacer()
                Button(lang("查看进度", "View progress")) { model.queue.showDetails = true }
                    .foregroundStyle(colors.action)
                    .accessibilityIdentifier("software.progress")
            } else if pending != nil {
                ProgressView().controlSize(.small)
                Text(lang("正在核对软件清单…", "Checking packages…"))
                Spacer()
                Button(lang("取消", "Cancel"), action: cancel)
            } else if !selection.ids.isEmpty {
                HStack(spacing: -6) {
                    ForEach(selection.chosen.prefix(3)) { row in
                        PackageIcon(row: row).frame(width: 31, height: 31)
                    }
                }
                Text(lang("已选 \(selection.ids.count) 项", "\(selection.ids.count) selected")).fontWeight(.medium)
                Button(onlySelected ? lang("返回列表", "Back to list") : lang("查看已选", "Show selected")) {
                    onlySelected.toggle()
                }
                .foregroundStyle(colors.action)
                .accessibilityIdentifier("software.selected")
                Button(lang("清空", "Clear")) { selection.clear() }.foregroundStyle(colors.secondary)
                Spacer(minLength: 2)
                Button { prepare(selection.chosen) } label: {
                    Label(lang(action.verb(lang) + "所选", action.verb(lang) + " selected"),
                          systemImage: action == .remove ? "trash" : "arrow.down.to.line")
                }
                .buttonStyle(PrimaryStyle())
                .disabled(locked)
                .accessibilityIdentifier("software.review")
            } else if action == .remove {
                Button(lang("管理其他应用", "Manage other apps")) { model.navigate(to: .uninstall) }
                Spacer()
            }
        }
        .buttonStyle(.borderless).lineLimit(1).frame(height: 64)
    }

    private func display(_ items: [SoftwareUpdate]) {
        visible = items
        if action == .install {
            if let inspected, items.contains(inspected) { return }
            showInspector = false
            inspected = query.isEmpty && !onlySelected ? nil : items.first
        }
    }

    private func requestFilter() {
        filtering = true
        limit = 100
        filterID &+= 1
    }

    private func filter() async {
        if onlySelected {
            display(selection.chosen)
            filtering = false
            return
        }
        let items = selection.rows
        let term = query.lowercased().filter { !$0.isWhitespace && !"-_.".contains($0) }
        let scope = source
        let current = filterID
        if !term.isEmpty {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
        }
        let found = await Task.detached(priority: .userInitiated) {
            items.filter { (scope.isEmpty || $0.source == scope) && (term.isEmpty || $0.searchKey.contains(term)) }
        }.value
        guard !Task.isCancelled, current == filterID else { return }
        display(found)
        filtering = false
    }

    private func load(preserveSelection: Bool) async {
        cancel()
        if !preserveSelection {
            onlySelected = false
            selection = PackageSelection(rows: [])
            detailVersions.removeAll()
        }
        visible = []
        if !preserveSelection {
            inspected = nil
            showInspector = false
        }
        checkedAt = nil
        filterID &+= 1
        checking = true
        error = nil
        let bridge = Bridge(language: lang.rawValue)
        defer { bridge.cancel() }
        do {
            let args = action == .update ? ["updates"] : ["packages-list", action.id]
            let rows = try await bridge.request(args, as: [SoftwareUpdate].self)
            guard !Task.isCancelled else { return }
            if action == .update { model.updates = rows; checkedAt = Date() }
            selection = selection.refreshed(with: rows)
            if selection.ids.isEmpty { onlySelected = false }
            if query.isEmpty && source.isEmpty && !onlySelected {
                filterID &+= 1
                display(rows)
                filtering = false
            } else {
                requestFilter()
            }
        } catch {
            guard !Task.isCancelled else { return }
            if action == .update { model.updates = nil }
            selection.clear()
            onlySelected = false
            self.error = error.localizedDescription
        }
        checking = false
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func prepare(_ items: [SoftwareUpdate]) {
        guard !locked, review == nil, !items.isEmpty else { return }
        if action == .update || action == .install {
            let request = items.map { item in
                var row = item
                if action == .install, let version = detailVersions[item.id] { row.target = version }
                return row
            }
            guard model.queue.submit(request, action: action, language: lang) else { return }
            selection.remove(Set(items.map(\.id)))
            return
        }
        guard action == .remove else { return }
        let bridge = Bridge(language: lang.rawValue)
        pending = bridge
        Task {
            do {
                let plan = try await bridge.reviewPackages(.remove, items: items)
                guard bridge === pending else { return }
                review = ReviewSession(.remove(items), plan: plan, owner: bridge)
            } catch {
                guard bridge === pending else { return }
                bridge.cancel()
                planError = error.localizedDescription
            }
            pending = nil
        }
    }
}

struct PackageIcon: View {
    @Environment(\.palette) private var colors
    let row: SoftwareUpdate
    @ViewState private var image: NSImage?

    private var badge: (String, Color) {
        let token = row.name.split(separator: "/").last.map(String.init) ?? row.name
        switch token.lowercased() {
        case "git", "gh", "git-lfs": return ("point.3.connected.trianglepath.dotted", colors.orange)
        case "obsidian": return ("doc.text", colors.violet)
        case "ffmpeg", "mpv", "vlc", "iina": return ("film", colors.violet)
        case "firefox@developer-edition": return ("curlybraces", colors.violet)
        case "firefox@nightly": return ("moon.stars", colors.blue)
        case "curl", "wget", "firefox", "google-chrome": return ("globe", colors.blue)
        case "bat", "ripgrep", "jq": return ("doc.text", colors.orange)
        case "cmake", "gcc", "make", "buildkit": return ("hammer.fill", colors.violet)
        case "fastfetch", "htop", "btop": return ("gauge.with.dots.needle.50percent", colors.blue)
        case "fish", "zsh", "bash": return ("terminal", colors.violet)
        case "docker", "podman": return ("shippingbox.fill", colors.blue)
        default: return (row.source == "cask" ? "square.grid.2x2" : "chevron.left.forwardslash.chevron.right",
                         [colors.blue, colors.violet, colors.orange][token.utf8.reduce(0) { ($0 + Int($1)) % 3 }])
        }
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                let (symbol, color) = badge
                GeometryReader { proxy in
                    let size = min(proxy.size.width, proxy.size.height)
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(color.gradient)
                        .overlay {
                            Image(systemName: symbol).foregroundStyle(.white)
                                .font(.system(size: size * 0.49, weight: .medium))
                        }
                }
            }
        }
        .accessibilityHidden(true)
        .task(id: row.appPath) {
            image = nil
            guard let path = row.appPath else { return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            image = NSWorkspace.shared.icon(forFile: path)
        }
    }
}

private struct PackageRow: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let row: SoftwareUpdate
    let action: PackageAction
    let selected: Bool
    let status: String?
    let toggle: () -> Void
    let single: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 20) {
                    Image(systemName: selected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(selected ? colors.action : colors.secondary.opacity(0.75))
                        .font(.system(size: 18)).frame(width: 18)
                    PackageLabel(row: row, action: action)
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("software.row." + row.id)
            .disabled(status != nil)
            if let status {
                Text(status).font(.callout.weight(.medium))
                    .foregroundStyle(colors.secondary).frame(minWidth: 72)
                    .accessibilityIdentifier("software.status." + row.id)
            } else if action == .update {
                Button(action.verb(lang), action: single)
                    .buttonStyle(RowActionStyle())
                    .accessibilityLabel(lang("仅更新 ", "Update only ") + row.name)
                    .accessibilityIdentifier("software.single." + row.id)
            }
        }
        .padding(.leading, 18).padding(.trailing, 14)
        .modifier(SelectionBackground(selected: selected))
        .overlay(alignment: .bottom) {
            if !selected { Rule().padding(.leading, 112).padding(.trailing, 10) }
        }
    }
}

struct PackageLabel: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let row: SoftwareUpdate
    let action: PackageAction
    var reviewing = false

    private var subtitle: String {
        let kind = row.source == "cask" ? lang("应用", "App") : lang("命令行工具", "CLI tool")
        switch action {
        case .install: return kind
        case .remove: return (reviewing ? kind + " · " : "") + row.current
        case .update: return (reviewing ? kind + " · " : "") + row.current + " → " + row.target
        }
    }

    private var displayName: String {
        guard !reviewing, let path = row.appPath else { return row.name }
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    var body: some View {
        HStack(spacing: 14) {
            PackageIcon(row: row).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: displayName).font(.system(size: action == .install ? 15 : 16, weight: .semibold))
                    .lineLimit(action == .install ? 2 : 1).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: subtitle).font(.system(size: 13.5)).foregroundStyle(colors.secondary)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .help(row.name + "  ·  " + subtitle)
    }
}

private struct InstallRow: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let row: SoftwareUpdate
    let viewing: Bool
    let added: Bool
    let status: String?
    let locked: Bool
    let inspect, install: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: inspect) {
                HStack(spacing: 5) {
                    PackageLabel(row: row, action: .install)
                    if added {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.action)
                            .accessibilityLabel(lang("已加入清单", "Added to selection"))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("software.row." + row.id)
            .accessibilityAddTraits(viewing ? .isSelected : [])
            if let status {
                Text(status).font(.callout.weight(.medium)).foregroundStyle(colors.secondary)
                    .accessibilityIdentifier("software.status." + row.id)
            } else {
                Button(lang("安装", "Install"), action: install)
                    .buttonStyle(RowActionStyle())
                    .disabled(locked)
                    .accessibilityLabel(lang("安装 ", "Install ") + row.name)
                    .accessibilityIdentifier("software.installNow." + row.id)
            }
        }
        .padding(.horizontal, 10)
        .modifier(SelectionBackground(selected: viewing))
        .overlay(alignment: .bottom) { if !viewing { Rule().padding(.leading, 66) } }
    }
}

private struct InstallInspector: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let row: SoftwareUpdate
    let added: Bool
    let status: String?
    let compact: Bool
    let locked: Bool
    let onVersion: (String) -> Void
    let back: () -> Void
    let single: () -> Void
    let add: () -> Void
    @ViewState private var info: PackageInfo?
    @ViewState private var error: String?
    @ViewState private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if compact {
                Button(action: back) {
                    Label(lang("返回结果", "Back to results"), systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("software.back")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 18) {
                        PackageIcon(row: row).frame(width: 90, height: 90)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: info.flatMap { $0.title.isEmpty ? nil : $0.title } ?? row.name)
                                .font(.system(size: 25, weight: .bold)).lineLimit(2).truncationMode(.middle)
                            if let info, !info.title.isEmpty, info.title.caseInsensitiveCompare(row.name) != .orderedSame {
                                Text(verbatim: row.name).foregroundStyle(colors.secondary)
                                    .lineLimit(2).textSelection(.enabled)
                            }
                            HStack(spacing: 14) {
                                if let status {
                                    Text(status).foregroundStyle(colors.action).fontWeight(.medium)
                                } else {
                                    Button(lang("安装", "Install"), action: single)
                                        .buttonStyle(PrimaryStyle())
                                        .accessibilityIdentifier("software.single." + row.id)
                                    Button(added ? lang("移出清单", "Remove from list") : lang("加入清单", "Add to list"), action: add)
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(colors.action)
                                        .accessibilityIdentifier("software.add." + row.id)
                                }
                            }
                            .disabled(locked)
                        }
                        Spacer(minLength: 0)
                    }
                    Rule()
                    if let info, !info.description.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(lang("简介", "About")).font(.system(size: 18, weight: .semibold))
                            Text(verbatim: info.description).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(spacing: 0) {
                        if let info, !info.version.isEmpty {
                            detail(lang("版本", "Version"), info.version == "latest" ?
                                   lang("上游最新版（无固定版本）", "Latest (unversioned)") : info.version)
                            Rule()
                        }
                        detail(lang("类型", "Type"), row.source == "cask" ? lang("应用", "App") : lang("命令行工具", "CLI tool"))
                        Rule()
                        detail(lang("来源", "Source"), "Homebrew")
                    }
                    .padding(.horizontal, 16)
                    .background(colors.grouped, in: RoundedRectangle(cornerRadius: 10))
                    if let url = info?.website {
                        Link(destination: url) {
                            Label(lang("访问官网 ↗", "Visit website ↗"), systemImage: "globe")
                        }
                        .foregroundStyle(colors.action).help(url.absoluteString)
                    }
                    if let error {
                        HStack {
                            Text(lang("无法读取更多详情", "Additional details unavailable"))
                                .foregroundStyle(colors.secondary).help(error)
                            Button(lang("重试", "Retry")) { retry += 1 }
                        }
                    } else if info == nil {
                        ProgressView(lang("正在读取详情", "Loading details")).controlSize(.small)
                    }
                }
                .padding(.top, 14).padding(.bottom, 10)
            }
            .accessibilityIdentifier("software.detail." + row.id)
            Label(lang("安装会在后台进行，完成后在窗口右上角提醒你。",
                       "Installs run in the background. Look for the result in the top-right corner."),
                  systemImage: "arrow.down.circle")
                .font(.callout).foregroundStyle(colors.secondary)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .task(id: retry) {
            error = nil
            let bridge = Bridge(language: lang.rawValue)
            defer { bridge.cancel() }
            do {
                try await Task.sleep(for: .milliseconds(180))
                let result = try await bridge.request(["package-info", row.source, row.name], as: PackageInfo.self)
                guard !Task.isCancelled else { return }
                guard result.source == row.source, result.name == row.name else {
                    throw BridgeError(message: lang("软件包标识已变化", "Package identity changed"))
                }
                info = result
                if !result.version.isEmpty { onVersion(result.version) }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func detail(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(colors.secondary)
            Spacer(minLength: 10)
            Text(verbatim: value).textSelection(.enabled).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 42)
    }
}
