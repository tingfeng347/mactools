import SwiftUI

struct ToolsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @Environment(\.workspace) private var workspace
    @ViewState private var pending: Bridge?
    @ViewState private var output = false
    @ViewState private var help = false
    @ViewState private var search: FileSearch?
    @ViewState private var minutes = 30

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar(title: search?.mode.title(lang) ?? Page.tools.title(lang), refresh: false) {
                Spacer()
                IconButton(lang("使用指南", "Getting started"), "questionmark.circle") { help = true }
                    .accessibilityIdentifier("tools.help")
            }
            if let search {
                FileResultsView(search: search) {
                    self.search = nil
                } choose: {
                    choose(search.mode)
                }
                .id(search.id)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            heading(lang("整理文件", "Organize files"))
                            HStack(spacing: 16) {
                                ForEach(FileSearchMode.allCases) { mode in
                                    fileCard(mode)
                                }
                            }
                            Label(lang("只查看你选择的文件夹，不会移动或删除文件。",
                                       "Only the folder you choose is checked. No files are moved or deleted."),
                                  systemImage: "lock")
                                .font(.system(size: 13)).foregroundStyle(colors.secondary).padding(.top, 12)
                            heading(lang("日常使用", "Everyday tools")).padding(.top, 30)
                            VStack(spacing: 0) {
                                awakeRow
                                Rule().padding(.leading, 58)
                                checkRow.id("tools.check")
                            }
                            .padding(.horizontal, 18)
                            .modifier(ToolSurface())
                            if pending == nil, let report = model.lastCheck {
                                checkReport(report)
                            }
                        }
                        .frame(maxWidth: 1020)
                        .padding(.horizontal, 25).padding(.top, 16).padding(.bottom, 25)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: model.lastCheckDate) {
                        if model.lastCheck != nil { reader.scrollTo("tools.check", anchor: .top) }
                    }
                }
            }
        }
        .sheet(isPresented: $help) { GettingStarted() }
        .onDisappear { cancel() }
    }

    private func heading(_ value: String) -> some View {
        Text(value).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            .padding(.bottom, 13)
    }

    private func icon(_ name: String, _ tint: Color, large: Bool = false) -> some View {
        let size: CGFloat = large ? 48 : 42
        return Image(systemName: name).font(.system(size: large ? 23 : 20, weight: .medium))
            .foregroundStyle(tint).frame(width: size, height: size)
            .background(tint.opacity(colors.dark ? 0.19 : 0.11), in: RoundedRectangle(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }

    private func fileCard(_ mode: FileSearchMode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            icon(mode.symbol, mode == .large ? colors.blue : colors.violet, large: true)
            Text(mode.title(lang)).font(.system(size: 19, weight: .semibold)).padding(.top, 15)
            Text(mode.hint(lang)).font(.system(size: 14)).foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Spacer(minLength: 15)
            Button {
                choose(mode)
            } label: {
                Label(lang("选择文件夹…", "Choose folder…"), systemImage: "folder")
            }
            .buttonStyle(RowActionStyle())
            .accessibilityLabel(mode.title(lang) + lang("，选择文件夹", ", choose folder"))
            .accessibilityIdentifier("tools." + mode.id)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: workspace.compact ? 202 : 216, maxHeight: .infinity, alignment: .leading)
        .modifier(ToolSurface())
    }

    private func choose(_ mode: FileSearchMode) {
        Task {
            if let next = await FileSearch.choose(mode, lang: lang), model.page == .tools {
                search = next
            }
        }
    }

    private var awakeRow: some View {
        HStack(spacing: 16) {
            icon("cup.and.saucer", colors.dark ? colors.orange : Color(rgb: 0xCA7028))
            VStack(alignment: .leading, spacing: 5) {
                Text(lang("保持唤醒", "Keep awake")).font(.system(size: 16, weight: .semibold))
                if let end = model.awake.until {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let remaining = Int(max(0, end.timeIntervalSince(tick.date).rounded(.up)))
                        let time = String(format: "%02d:%02d", remaining / 60, remaining % 60)
                        Text(lang("剩余 \(time)，到时自动结束。", "\(time) left. Stops automatically."))
                            .monospacedDigit().foregroundStyle(colors.secondary)
                    }
                } else {
                    Text(lang("下载时让 Mac 避免自动休眠，屏幕仍可关闭。",
                              "Keep downloads going while the display sleeps."))
                        .foregroundStyle(colors.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 14))
            Spacer(minLength: 0)
            if model.awake.until != nil {
                Button(lang("结束", "Stop")) { model.awake.stop() }
                    .buttonStyle(RowActionStyle()).accessibilityIdentifier("tools.awake.stop")
            } else {
                Menu {
                    ForEach([15, 30, 60, 120], id: \.self) { duration in
                        Button { minutes = duration } label: {
                            if minutes == duration { Label(durationText(duration), systemImage: "checkmark") }
                            else { Text(durationText(duration)) }
                        }
                    }
                } label: {
                    Text(durationText(minutes))
                }
                .menuStyle(.borderlessButton).fixedSize().accessibilityIdentifier("tools.awake.duration")
                Button(lang("开始", "Start")) { model.awake.start(seconds: minutes * 60) }
                    .buttonStyle(RowActionStyle()).accessibilityIdentifier("tools.awake.start")
            }
        }
        .padding(.vertical, 16).frame(minHeight: 86)
    }

    private func durationText(_ duration: Int) -> String {
        if duration < 60 { return lang("\(duration) 分钟", "\(duration) min") }
        return lang("\(duration / 60) 小时", "\(duration / 60) hr")
    }

    private var checkRow: some View {
        HStack(spacing: 16) {
            icon("stethoscope", colors.blue)
            VStack(alignment: .leading, spacing: 5) {
                Text(lang("安装或更新遇到问题？", "Trouble installing or updating?"))
                    .font(.system(size: 16, weight: .semibold))
                Text(checkHint)
                    .font(.system(size: 14)).foregroundStyle(colors.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if pending != nil {
                ProgressView().controlSize(.small)
                Button(lang("取消", "Cancel"), action: cancel)
                    .buttonStyle(RowActionStyle()).accessibilityIdentifier("tools.cancel")
            } else {
                Button(model.lastCheck == nil ? lang("检查", "Check") : lang("重新检查", "Recheck"), action: diagnose)
                    .buttonStyle(RowActionStyle()).accessibilityIdentifier("tools.diagnose")
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
        .padding(.vertical, 16).frame(minHeight: 86)
    }

    private var checkHint: String {
        if pending != nil { return lang("正在检查下载连接和软件列表…", "Checking downloads and the software list…") }
        guard let report = model.lastCheck else {
            return lang("检查网络连接和软件列表能否正常使用。", "Check the connection and software list.")
        }
        let count = report.checks?.filter(\.needsAttention).count ?? 0
        if count > 0 { return lang("有 \(count) 项需要留意，请查看下方建议。", "\(count) items need attention. See below.") }
        if !report.success { return lang("检查未完成，请稍后重试。", "Couldn’t finish the check. Try again later.") }
        return lang("检查完成，未发现异常。", "No issues found.")
    }

    private func checkReport(_ report: ActionResult) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            let issues = report.checks?.filter(\.needsAttention) ?? []
            if !issues.isEmpty {
                ForEach(issues) { issue in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(colors.orange)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(issue.title).fontWeight(.medium)
                            Text(issue.detail).font(.callout).foregroundStyle(colors.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if issue.id == "dependency: brew" {
                                Link(lang("了解如何安装 Homebrew", "How to install Homebrew"),
                                     destination: URL(string: "https://brew.sh/")!)
                            }
                        }
                    }
                }
            }
            DisclosureGroup(lang("查看检查详情", "Show check details"), isExpanded: $output) {
                OutputText(value: report.output).frame(height: 210)
            }
            .accessibilityIdentifier("tools.output")
        }
        .padding(.top, 16).padding(.horizontal, 15)
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func diagnose() {
        guard pending == nil else { return }
        output = false
        let source = Bridge(language: lang.rawValue)
        pending = source
        Task {
            defer {
                if pending === source { pending = nil }
                source.cancel()
            }
            do {
                let report = try await source.request(["doctor"], as: ActionResult.self)
                guard pending === source else { return }
                model.lastCheck = report
                model.lastCheckDate = Date()
            } catch {
                guard pending === source else { return }
                model.lastCheckDate = Date()
                model.lastCheck = ActionResult(output: error.localizedDescription, success: false)
            }
        }
    }
}

private struct ToolSurface: ViewModifier {
    @Environment(\.palette) private var colors
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content.background(colors.card, in: shape)
            .overlay { shape.strokeBorder(colors.divider, lineWidth: 1 / scale).allowsHitTesting(false) }
    }
}

private struct GuideItem: View {
    let symbol: String
    let topic: String
    let detail: String
    @Environment(\.palette) private var colors

    var body: some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: symbol).frame(width: 24).foregroundStyle(colors.blue)
            VStack(alignment: .leading, spacing: 5) {
                Text(topic).font(.headline)
                Text(detail).foregroundStyle(colors.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct GettingStarted: View {
    @Environment(\.language) private var lang
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(lang("使用指南", "Getting started")).font(.title2.bold())
            GuideItem(symbol: "shippingbox", topic: lang("安装与更新", "Install and update"),
                      detail: lang("搜索软件，点击“安装”或“更新”即可继续做其他事。在右上角查看进度，或取消等待中的任务。软件管理需要 Homebrew。",
                                   "Search for software, then click Install or Update. Use the top-right status to see progress or cancel waiting tasks. Requires Homebrew."))
            GuideItem(symbol: "trash", topic: lang("卸载应用", "Remove an app"),
                      detail: lang("在卸载页选择应用，默认保留个人数据。需要清理残留时再开启扫描，请先核对要删除的内容。",
                                   "Select an app in Uninstall. Personal files are kept by default. Enable Scan leftovers only if needed and check what will be removed."))
            GuideItem(symbol: "paintbrush", topic: lang("清理空间", "Free up space"),
                      detail: lang("勾选项目后先扫描估算大小，再查看清理计划。扫描不会删除文件。扩展扫描可能请求额外权限。",
                                   "Select categories and scan for estimates. Scanning removes nothing. Review before cleaning. Extended scans may request access."))
            GuideItem(symbol: "folder", topic: lang("实用工具", "Tools"),
                      detail: lang("选择文件夹查找大文件或重复副本，再到访达中查看。下载时间较长时，可让 Mac 暂时保持唤醒。",
                                   "Find large files or copies in a folder and reveal them in Finder. Keep your Mac awake during longer downloads."))
            GuideItem(symbol: "waveform.path.ecg", topic: lang("检查运行情况", "Check performance"),
                      detail: lang("在监控页双击进程查看详情。不确定进程用途时，请勿结束它。",
                                   "Double-click a process in Monitor for details. Avoid quitting unfamiliar processes."))
            HStack {
                Spacer()
                Button(lang("知道了", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 510)
    }
}
