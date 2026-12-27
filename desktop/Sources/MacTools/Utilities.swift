import SwiftUI

struct SoftwarePage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var error: String?
    @ViewState private var checking = true
    @ViewState private var query = ""

    var body: some View {
        VStack(spacing: 16) {
            Heading(lang("软件管理", "Software")) {
                SearchField(lang("搜索更新", "Search updates"), query: $query, id: "software.search")
                    .frame(maxWidth: 305)
            }
            HStack(spacing: 14) {
                TerminalLink(title: lang("安装软件", "Install packages"), symbol: "plus.square", arguments: ["install"])
                TerminalLink(title: lang("选择更新", "Choose updates"), symbol: "arrow.down.to.line", arguments: ["update"])
                TerminalLink(title: lang("卸载软件", "Remove packages"), symbol: "trash", arguments: ["remove"])
            }
            .frame(height: 88)
            .disabled(checking)
            VStack(spacing: 10) {
                HStack {
                    Text(lang("可用更新", "Available updates")).font(.system(size: 20, weight: .semibold))
                    if !checking, let updates = model.updates {
                        Text(String(updates.count)).foregroundStyle(colors.secondary)
                    }
                    Spacer()
                    Button(lang("检查更新", "Check for updates"), action: model.reload)
                        .disabled(checking)
                        .accessibilityIdentifier("software.check")
                }
                .frame(height: 33)
                Rule()
                if let error {
                    Placeholder(title: lang("无法检查更新", "Cannot check updates"),
                                symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
                } else if checking {
                    Placeholder(title: lang("正在检查 Homebrew 更新", "Checking Homebrew updates"))
                } else if let updates = model.updates {
                    updateList(updates)
                } else {
                    Placeholder(title: lang("请在终端操作完成后重新检查", "Check again when the Terminal operation finishes"),
                                symbol: "arrow.clockwise")
                }
            }
            .padding(19)
            .panelCard()
        }
        .task(id: model.refresh) {
            let request = Bridge(language: lang.rawValue)
            defer { request.cancel() }
            checking = true
            error = nil
            do {
                let updates = try await request.request(["updates"], as: [SoftwareUpdate].self)
                guard !Task.isCancelled else { return }
                model.updates = updates
            } catch {
                guard !Task.isCancelled else { return }
                model.updates = nil
                self.error = error.localizedDescription
            }
            checking = false
        }
    }

    @ViewBuilder private func updateList(_ updates: [SoftwareUpdate]) -> some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = updates.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
            || $0.source.localizedCaseInsensitiveContains(term) }
        if rows.isEmpty {
            if updates.isEmpty {
                Placeholder(title: lang("暂无可用更新", "No updates available"), symbol: "checkmark.circle")
            } else {
                Placeholder(title: lang("没有匹配的更新", "No matching updates"), symbol: "magnifyingglass")
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 12) {
                            Image(systemName: row.source == "cask" ? "app" : "shippingbox")
                                .font(.system(size: 18)).foregroundStyle(colors.secondary).frame(width: 24)
                            Text(row.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                .help(row.name)
                            Spacer()
                            Text(row.current).foregroundStyle(colors.secondary)
                            Image(systemName: "arrow.right").foregroundStyle(colors.secondary)
                            Text(row.target)
                        }
                        .lineLimit(1)
                        .frame(height: 49)
                        .padding(.horizontal, 6)
                        .textSelection(.enabled)
                        Rule().padding(.leading, 41)
                    }
                }
            }
        }
    }
}

struct ToolsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var pending: Bridge?

    var body: some View {
        VStack(spacing: 16) {
            Heading(lang("工具", "Tools")) {}
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: "stethoscope").font(.system(size: 27)).foregroundStyle(colors.secondary)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(lang("环境诊断", "Diagnostics")).font(.system(size: 19, weight: .semibold))
                        Text(lang("检查 Homebrew、缓存和网络连通性", "Check Homebrew, caches and network access"))
                            .foregroundStyle(colors.secondary)
                    }
                    Spacer()
                    if pending != nil {
                        Button(lang("取消", "Cancel")) { cancel() }.accessibilityIdentifier("tools.cancel")
                    } else {
                        Button(lang("运行诊断", "Run checks")) { diagnose() }
                            .buttonStyle(PrimaryStyle()).accessibilityIdentifier("tools.diagnose")
                    }
                }
                Rule()
                if pending != nil {
                    Placeholder(title: lang("正在诊断环境", "Running checks"))
                } else if let result = model.lastCheck {
                    Text(result.success ? lang("检查完成", "Checks completed") : lang("发现问题，请查看报告", "Review issues below"))
                        .font(.headline)
                    OutputText(value: result.output)
                        .background(colors.background, in: RoundedRectangle(cornerRadius: 10))
                } else {
                    Placeholder(title: lang("诊断报告将在这里显示", "Results will appear here"), symbol: "doc.text.magnifyingglass")
                }
            }
            .padding(20)
            .panelCard()
            HStack(spacing: 14) {
                TerminalLink(title: lang("AI 工具", "AI clients"), symbol: "curlybraces", arguments: ["ai"])
                TerminalLink(title: lang("镜像管理", "Mirrors"), symbol: "network", arguments: ["mirror"])
                TerminalLink(title: lang("系统优化", "Optimize"), symbol: "slider.horizontal.3", arguments: ["optimize"])
            }
            .frame(height: 92)
        }
        .onChange(of: model.refresh) { diagnose() }
        .onDisappear { cancel() }
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func diagnose() {
        cancel()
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
            } catch {
                guard pending === source else { return }
                model.lastCheck = ActionResult(output: error.localizedDescription, success: false)
            }
        }
    }
}

private struct TerminalLink: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let title: String
    let symbol: String
    let arguments: [String]

    var body: some View {
        Button {
            model.terminal(arguments)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 21)).frame(width: 27)
                    .foregroundStyle(colors.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(lang("在终端打开", "Open in Terminal"))
                        .font(.system(size: 13)).foregroundStyle(colors.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").foregroundStyle(colors.secondary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .help("ma " + arguments.joined(separator: " "))
        .buttonStyle(HoverStyle())
        .padding(7)
        .panelCard()
        .accessibilityIdentifier("terminal." + arguments.joined(separator: "."))
    }
}
