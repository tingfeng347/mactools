import SwiftUI

enum CleanGroup: String, CaseIterable, Identifiable {
    case dev, app, system, other
    var id: String { rawValue }

    func title(_ lang: Language) -> String {
        switch self {
        case .dev: lang("开发工具", "Developer")
        case .app: lang("应用", "Apps")
        case .system: lang("系统", "System")
        case .other: lang("其他", "Other")
        }
    }

    var symbol: String {
        switch self {
        case .dev: "chevron.left.forwardslash.chevron.right"
        case .app: "square.3.layers.3d"
        case .system: "gearshape"
        case .other: "archivebox"
        }
    }

    func color(_ colors: Palette) -> Color {
        switch self {
        case .dev: colors.blue
        case .app: colors.violet
        case .system: colors.orange
        case .other: colors.secondary
        }
    }
}

extension CleanCategory {
    var section: CleanGroup { CleanGroup(rawValue: group) ?? .other }
}

struct CleanSelection {
    private(set) var categories: [CleanCategory]
    private(set) var ids = Set<String>()
    private(set) var scanned = Set<String>()

    init(_ categories: [CleanCategory]) { self.categories = categories }

    var chosen: [CleanCategory] { categories.filter { ids.contains($0.id) } }

    mutating func set(_ category: CleanCategory, _ selected: Bool) {
        if selected { ids.insert(category.id) } else { ids.remove(category.id) }
    }

    mutating func clear() { ids.removeAll() }

    mutating func update(_ estimates: [CleanCategory]) {
        for item in estimates {
            if let i = categories.firstIndex(where: { $0.id == item.id }) {
                categories[i] = item
                scanned.insert(item.id)
            }
        }
    }

    func matching(_ query: String, group: CleanGroup?, onlySelected: Bool) -> [CleanCategory] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return categories.filter { item in
            (!onlySelected || ids.contains(item.id)) && (group == nil || group == item.section)
            && (term.isEmpty || [item.name, item.detail, item.id].contains { $0.localizedCaseInsensitiveContains(term) })
        }
    }
}

struct CleanPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var selection = CleanSelection([])
    @ViewState private var extended = false
    @ViewState private var loading = true
    @ViewState private var error: String?
    @ViewState private var query = ""
    @ViewState private var group: CleanGroup?
    @ViewState private var onlySelected = false
    @ViewState private var pending: Bridge?
    @ViewState private var preparing = false
    @ViewState private var review: ReviewSession?

    var body: some View {
        VStack(spacing: 15) {
            Heading(lang("系统清理", "System cleanup")) {
                ScanScopeToggle(extended: $extended, title: lang("扩展扫描", "Extended scan"),
                                detail: lang("显示更多清理项目。扫描时 macOS 可能请求访问下载、废纸篓或其他应用的数据。",
                                             "Show more categories. macOS may request access to Downloads, Trash or other apps’ data when scanning."))
                    .disabled(loading || pending != nil)
                SearchField(lang("搜索清理项目", "Search categories"), query: $query, id: "clean.search")
                    .frame(maxWidth: 307)
                if pending != nil {
                    Button(lang("取消", "Cancel")) { cancelPending() }
                        .accessibilityIdentifier("clean.cancel")
                } else {
                    Button {
                        requestPlan(scan: true)
                    } label: {
                        Label(lang("扫描所选", "Scan selected"), systemImage: "magnifyingglass.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(selection.ids.isEmpty || loading)
                    .accessibilityIdentifier("clean.scan")
                }
            }
            if loading {
                Placeholder(title: lang("正在读取清理项目", "Loading categories")).panelCard()
            } else if let error, selection.categories.isEmpty {
                Placeholder(title: lang("无法列出清理项目", "Categories unavailable"),
                            symbol: "exclamationmark.triangle", detail: error, retry: model.reload).panelCard()
            } else {
                CleanSummary(selection: selection, group: $group, pending: pending != nil, preparing: preparing)
                    .disabled(pending != nil)
                    .panelCard()
                list
                    .disabled(pending != nil)
                    .panelCard()
            }
        }
        .task(id: [model.refresh, extended ? 1 : 0]) {
            group = nil
            cancelPending()
            loading = true
            error = nil
            onlySelected = false
            selection = CleanSelection([])
            let source = Bridge(language: lang.rawValue)
            defer { source.cancel() }
            do {
                let categories = try await source.request(["categories"], as: [CleanCategory].self)
                guard !Task.isCancelled else { return }
                selection = CleanSelection(categories.filter { extended || $0.extended != true })
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
        .onDisappear { cancelPending() }
        .sheet(item: $review) { session in
            ReviewSheet(session: session) { outcome in
                if outcome == .attempted {
                    model.reload()
                }
            }
        }
        .alert(lang("操作未完成", "Operation failed"), isPresented: Binding(
            get: { error != nil && !selection.categories.isEmpty },
            set: { if !$0 { error = nil } }
        )) {
            Button(lang("好", "OK"), role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var list: some View {
        let matches = selection.matching(query, group: group, onlySelected: onlySelected)
        return VStack(spacing: 8) {
            HStack {
                Text(lang("清理项目", "Categories")).font(.system(size: 18, weight: .semibold))
                Text(String(matches.count)).foregroundStyle(colors.secondary)
                Spacer()
                Button(onlySelected ? lang("显示全部", "Show all") : lang("仅看已选", "Show selected")) {
                    onlySelected.toggle()
                    query = ""
                    group = nil
                }
                .buttonStyle(.borderless)
                .disabled(selection.ids.isEmpty && !onlySelected)
                .accessibilityIdentifier("clean.selected")
                Button(lang("清空选择", "Deselect all")) {
                    selection.clear()
                    onlySelected = false
                }
                .buttonStyle(.borderless)
                .disabled(selection.ids.isEmpty)
                .accessibilityIdentifier("clean.deselect")
            }
            .padding(.horizontal, 7)
            .frame(height: 34)
            if matches.isEmpty {
                Placeholder(title: lang("没有匹配的项目", "No matching categories"), symbol: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { item in
                            CleanRow(item: item,
                                     selected: Binding(get: { selection.ids.contains(item.id) },
                                                       set: { selection.set(item, $0) }),
                                     scanned: selection.scanned.contains(item.id))
                            Rule().padding(.leading, 74)
                        }
                    }
                }
            }
            HStack {
                let n = selection.ids.count
                Text(lang("已选 \(n) 项", "\(n) selected")).fontWeight(.medium)
                if n > 0, let size = Metric.sum(selection.chosen.map(\.size)) {
                    Text("·  " + lang("扫描合计 ", "Scanned ") + Metric.size(size))
                        .foregroundStyle(colors.secondary)
                }
                Spacer()
                Button(lang("查看清理计划", "Review cleanup")) { requestPlan(scan: false) }
                    .buttonStyle(PrimaryStyle())
                    .disabled(selection.ids.isEmpty || model.updating)
                    .accessibilityIdentifier("clean.review")
            }
            .padding(.horizontal, 7)
            .padding(.top, 4)
        }
        .padding(15)
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    private func requestPlan(scan: Bool) {
        let ids = (extended ? ["--extended"] : []) + selection.chosen.map(\.id)
        guard !selection.ids.isEmpty, pending == nil, review == nil else { return }
        let source = Bridge(language: lang.rawValue)
        pending = source
        preparing = !scan
        Task {
            defer { if pending === source { pending = nil } }
            do {
                if scan {
                    let entries = try await source.request(["estimate"] + ids, as: [CleanCategory].self)
                    guard pending === source else { return }
                    selection.update(entries)
                    model.scannedSize = Metric.sum(selection.chosen.map(\.size))
                    source.cancel()
                } else {
                    let plan = try await source.request(["clean"] + ids, as: ReviewedPlan.self)
                    guard pending === source else { return }
                    review = ReviewSession(.clean(count: selection.ids.count), plan: plan, owner: source)
                }
            } catch {
                guard pending === source else { return }
                source.cancel()
                self.error = error.localizedDescription
            }
        }
    }
}

private struct CleanSummary: View {
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    let selection: CleanSelection
    @Binding var group: CleanGroup?
    let pending: Bool
    let preparing: Bool

    var body: some View {
        let items = selection.chosen
        let measured = items.compactMap(\.size)
        let total = Metric.sum(measured) ?? 0
        let scanned = !selection.scanned.isDisjoint(with: selection.ids)
        let groups = CleanGroup.allCases.filter { group in selection.categories.contains { $0.section == group } }
        return HStack(spacing: 26) {
            VStack(alignment: .leading, spacing: 7) {
                if pending {
                    ProgressView().controlSize(.small)
                    Text(preparing ? lang("正在生成计划…", "Preparing preview…") : lang("正在扫描…", "Scanning…"))
                } else if scanned {
                    Text(lang("已测量 \(measured.count)/\(items.count) 项", "\(measured.count)/\(items.count) measured"))
                        .foregroundStyle(colors.secondary)
                    Text(measured.isEmpty ? "—" : Metric.size(total))
                        .font(.system(size: 28, weight: .bold))
                        .help(lang("扫描值可能重叠，实际释放量以执行结果为准。",
                                   "Scanned sizes may overlap. Actual space reclaimed may vary."))
                } else {
                    Text(lang("选择清理项目", "Choose categories")).font(.system(size: 18, weight: .semibold))
                    Text(lang("扫描估算大小，再核对计划", "Scan for sizes and review the plan"))
                        .font(.system(size: 13)).foregroundStyle(colors.secondary)
                }
            }
            .frame(minWidth: 226, alignment: .leading)
            VStack(spacing: 12) {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(groups) { current in
                            let members = (items.isEmpty ? selection.categories : items).filter { $0.section == current }
                            let subtotal = Metric.sum(members.compactMap(\.size)) ?? 0
                            let share = total > 0 ? Double(subtotal) / Double(total)
                                : Double(members.count) / Double(max(1, items.isEmpty ? selection.categories.count : items.count))
                            current.color(colors).opacity(0.77)
                                .frame(width: proxy.size.width * share)
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 14)
                .help(total > 0 ? lang("已测量的大小分布", "Measured sizes") : lang("项目数量分布", "Number of categories"))
                HStack(spacing: 12) {
                    ForEach(groups) { current in
                        let active = current == group
                        Button {
                            group = active ? nil : current
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(current.color(colors)).frame(width: 9, height: 9)
                                Text(current.title(lang)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .font(.system(size: 14, weight: active ? .semibold : .regular))
                            .padding(.horizontal, 6)
                            .frame(height: 24)
                        }
                        .buttonStyle(HoverStyle(selected: active))
                        .accessibilityIdentifier("clean.filter." + current.id)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        if current != groups.last { Spacer(minLength: 0) }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 104)
    }
}

private struct CleanRow: View {
    @Environment(\.palette) private var colors
    let item: CleanCategory
    @Binding var selected: Bool
    let scanned: Bool
    @ViewState private var expanded = false

    var body: some View {
        HStack(spacing: 14) {
            Toggle(item.name, isOn: $selected)
                .labelsHidden()
                .accessibilityIdentifier("clean.category." + item.id)
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.section.symbol).font(.system(size: 19))
                        .foregroundStyle(item.section.color(colors)).frame(width: 27)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.name).fontWeight(.medium).lineLimit(expanded ? nil : 1)
                            .truncationMode(.tail)
                        if expanded {
                            Text(item.detail).font(.system(size: 13)).foregroundStyle(colors.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: item.id).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(colors.secondary)
                        }
                    }
                    Spacer()
                    if scanned || item.size != nil {
                        Text(Metric.size(item.size)).font(.system(size: 14)).fixedSize()
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 12)
                .frame(minHeight: 47)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverStyle())
            .help(item.detail)
            .accessibilityIdentifier("clean.detail." + item.id)
        }
        .padding(.leading, 7)
    }
}
