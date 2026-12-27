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
        name.lowercased().filter { !$0.isWhitespace && !"-_.".contains($0) }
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

    private var placeholder: String {
        switch action {
        case .update: lang("搜索更新", "Search updates")
        case .install: lang("搜索可安装的软件，例如 Firefox", "Find packages, e.g. Firefox")
        case .remove: lang("搜索已安装的软件", "Search installed packages")
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Heading(lang("软件管理", "Software")) {
                SearchField(placeholder, query: $query, id: "software.search")
                    .frame(maxWidth: 350)
                    .disabled(pending != nil || onlySelected)
            }
            HStack(spacing: 8) {
                ForEach(PackageAction.allCases) { mode in
                    Button {
                        guard action != mode else { return }
                        action = mode
                        query = ""
                        source = ""
                    } label: {
                        Label(mode.title(lang), systemImage: mode.symbol)
                            .font(.system(size: 15, weight: action == mode ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(action == mode ? colors.text : colors.secondary)
                            .background(action == mode ? colors.card : .clear, in: RoundedRectangle(cornerRadius: 11))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(action == mode ? .isSelected : [])
                    .accessibilityIdentifier("software." + mode.id)
                }
            }
            .animation(reduceMotion ? nil : DesktopMotion.slide, value: action)
            .padding(4)
            .background(colors.highlight, in: RoundedRectangle(cornerRadius: 15))
            .disabled(pending != nil)
            VStack(spacing: 10) {
                controls
                Rule()
                if let error {
                    Placeholder(title: lang("无法获取软件列表", "Cannot load packages"),
                                symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
                    if error.contains("brew.sh") {
                        Link(lang("了解如何安装 Homebrew", "How to install Homebrew"),
                             destination: URL(string: "https://brew.sh/")!)
                    }
                } else if checking {
                    Placeholder(title: lang("正在读取 Homebrew 软件列表", "Loading Homebrew packages"))
                } else if visible.isEmpty {
                    let upToDate = action == .update && selection.rows.isEmpty
                    Placeholder(title: upToDate ? lang("Homebrew 暂无可用更新", "No Homebrew updates available")
                                : lang("没有找到匹配的软件", "No matching packages"),
                                symbol: upToDate ? "checkmark.circle" : "magnifyingglass")
                } else {
                    results
                }
                Rule()
                footer
            }
            .padding(.horizontal, 20).padding(.vertical, 15)
            .panelCard()
        }
        .task(id: "\(action.id)-\(model.refresh)-\(model.updateRevision)") { await load() }
        .onChange(of: model.updating) {
            if model.updating { selection.clear() }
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
        HStack(spacing: 14) {
            Text(onlySelected ? lang("已选软件", "Selected") : lang("软件包", "Packages")).font(.system(size: 18, weight: .semibold))
            if !checking && error == nil { Text("\(visible.count)").foregroundStyle(colors.secondary) }
            Spacer()
            ForEach(["", "cask", "formula"], id: \.self) { value in
                let title = value.isEmpty ? lang("全部", "All") :
                    value == "cask" ? lang("应用", "Apps") : lang("命令行工具", "CLI tools")
                Button { source = value } label: {
                    Text(title).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(source == value ? colors.text : colors.secondary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(source == value ? colors.highlight : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(source == value ? .isSelected : [])
                .disabled(onlySelected)
                .accessibilityIdentifier("software.filter." + value)
            }
            Button(action: model.reload) {
                Label(action == .update ? lang("检查更新", "Check for updates") : lang("刷新", "Refresh"),
                      systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless).disabled(checking)
            .accessibilityIdentifier("software.check")
        }
        .frame(height: 34).disabled(pending != nil)
    }

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(visible.prefix(action == .install ? limit : visible.count)) { row in
                    let selected = selection.ids.contains(row.id)
                    Button { selection.toggle([row]) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: selected ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selected ? colors.blue : colors.secondary)
                                .font(.system(size: 17))
                            PackageLabel(row: row, action: action)
                        }
                        .lineLimit(1).frame(height: 60).padding(.horizontal, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverStyle(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("software.row." + row.id)
                    .help(row.name)
                    Rule().padding(.leading, 86)
                }
                if action == .install && visible.count > limit {
                    Button(lang("显示更多", "Show more")) { limit += 100 }
                        .buttonStyle(.borderless).padding(10)
                }
            }
        }
        .id(filterID)
        .disabled(filtering || pending != nil || model.updating)
    }

    private var footer: some View {
        let all = action == .update && !visible.isEmpty && visible.allSatisfy { selection.ids.contains($0.id) }
        return HStack(spacing: 14) {
            if action == .update && !onlySelected && !model.updating {
                Button(all ? lang("取消全选", "Deselect results") : lang("全选结果", "Select results")) {
                    selection.toggle(visible)
                }
                .disabled(visible.isEmpty || filtering || pending != nil)
                .accessibilityIdentifier("software.all")
            }
            if model.updating, let job = model.lastUpdate {
                Text(verbatim: job.updateNames).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(colors.secondary).help(job.updateNames)
            } else {
                Text(lang("已选 \(selection.ids.count) 项", "\(selection.ids.count) selected")).foregroundStyle(colors.secondary)
            }
            if !selection.ids.isEmpty {
                Button(onlySelected ? lang("返回列表", "Back to list") : lang("只看已选", "Show selected")) {
                    onlySelected.toggle()
                }
                .accessibilityIdentifier("software.selected")
                .disabled(pending != nil)
                Button(lang("清空", "Clear")) { selection.clear() }.disabled(pending != nil)
            }
            Spacer()
            if action == .remove && selection.ids.isEmpty && pending == nil {
                Button(lang("管理其他应用", "Manage other apps")) { model.navigate(to: .uninstall) }
            } else if !model.updating && selection.ids.isEmpty && pending == nil && !checking && error == nil && !visible.isEmpty {
                Text(action == .install ? lang("搜索后勾选想安装的软件", "Search and select packages")
                     : lang("点击软件行即可勾选", "Click a row to select it"))
                    .font(.callout).foregroundStyle(colors.secondary).lineLimit(1)
            }
            if model.updating {
                Button(lang("查看进度", "View progress")) { model.showUpdateDetails = true }
                    .accessibilityIdentifier("software.progress")
            } else if pending != nil {
                ProgressView().controlSize(.small)
                Button(lang("取消", "Cancel"), action: cancel)
            } else {
                Button(lang(action.verb(lang) + "所选", action.verb(lang) + " selected"), action: prepare)
                    .buttonStyle(PrimaryStyle())
                    .disabled(selection.ids.isEmpty || checking || filtering)
                    .accessibilityIdentifier("software.review")
            }
        }
        .buttonStyle(.borderless).frame(height: 39)
    }

    private func requestFilter() {
        filtering = true
        limit = 100
        filterID &+= 1
    }

    private func filter() async {
        if onlySelected {
            visible = selection.chosen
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
        visible = found
        filtering = false
    }

    private func load() async {
        cancel()
        onlySelected = false
        selection = PackageSelection(rows: [])
        visible = []
        filterID &+= 1
        checking = true
        error = nil
        let bridge = Bridge(language: lang.rawValue)
        defer { bridge.cancel() }
        do {
            let args = action == .update ? ["updates"] : ["packages-list", action.id]
            let rows = try await bridge.request(args, as: [SoftwareUpdate].self)
            guard !Task.isCancelled else { return }
            if action == .update { model.updates = rows }
            selection = PackageSelection(rows: rows)
            if query.isEmpty && source.isEmpty {
                filterID &+= 1
                visible = rows
                filtering = false
            } else {
                requestFilter()
            }
        } catch {
            guard !Task.isCancelled else { return }
            if action == .update { model.updates = nil }
            self.error = error.localizedDescription
        }
        checking = false
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func prepare() {
        let items = selection.chosen
        guard !model.busy, !items.isEmpty, pending == nil else { return }
        let bridge = Bridge(language: lang.rawValue)
        pending = bridge
        Task {
            do {
                let plan = try await bridge.reviewPackages(action, items: items)
                guard bridge === pending else { return }
                review = ReviewSession(.packages(action, items.count), plan: plan, owner: bridge)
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
        switch token {
        case "git", "gh", "git-lfs": return ("point.3.connected.trianglepath.dotted", colors.orange)
        case "ffmpeg", "mpv", "vlc", "iina": return ("film", colors.violet)
        case "curl", "wget", "firefox", "google-chrome": return ("globe", colors.blue)
        case "bat", "ripgrep", "jq": return ("doc.text", colors.orange)
        case "cmake", "gcc", "make", "buildkit": return ("hammer.fill", colors.violet)
        case "fastfetch", "htop", "btop": return ("gauge.with.dots.needle.50percent", colors.blue)
        case "fish", "zsh", "bash": return ("terminal", colors.violet)
        case "docker", "podman": return ("shippingbox.fill", colors.blue)
        default: return (row.source == "cask" ? "app.fill" : "chevron.left.forwardslash.chevron.right",
                         [colors.blue, colors.violet, colors.orange][token.utf8.reduce(0) { ($0 + Int($1)) % 3 }])
        }
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                let (symbol, color) = badge
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.15))
                    .overlay { Image(systemName: symbol).foregroundStyle(color).font(.system(size: 18, weight: .medium)) }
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

struct PackageLabel: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let row: SoftwareUpdate
    let action: PackageAction

    var body: some View {
        HStack(spacing: 13) {
            PackageIcon(row: row).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name).fontWeight(.medium).truncationMode(.middle)
                Text(row.source == "cask" ? lang("应用", "App")
                     : lang("命令行工具", "CLI tool"))
                    .font(.system(size: 12)).foregroundStyle(colors.secondary)
            }
            Spacer()
            if action != .install {
                Text(row.current).foregroundStyle(colors.secondary)
                if action == .update {
                    Image(systemName: "arrow.right").foregroundStyle(colors.secondary)
                    Text(row.target).fontWeight(.medium)
                }
            }
        }
        .lineLimit(1)
        .help([row.name, row.current, row.target].filter { $0 != "-" }.joined(separator: "  "))
    }
}
