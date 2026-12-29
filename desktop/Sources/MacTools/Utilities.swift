import SwiftUI

struct ToolsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var pending: Bridge?
    @ViewState private var advanced = false

    @ViewState private var output = false
    @ViewState private var help = false

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar(title: lang("工具", "Tools"), refresh: false) {
                Spacer()
                IconButton(lang("使用指南", "Getting started"), "questionmark.circle") { help = true }
                    .accessibilityIdentifier("tools.help")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    summary
                    if pending != nil {
                        Placeholder(title: lang("正在诊断环境", "Running checks")).frame(height: 130)
                    } else if let result = model.lastCheck {
                        if let checks = result.checks, !checks.isEmpty {
                            Diagnostics(checks: checks)
                            DisclosureGroup(lang("详细报告", "Detailed report"), isExpanded: $output) {
                                OutputText(value: result.output).frame(height: 210)
                            }
                            .accessibilityIdentifier("tools.output")
                        } else {
                            Text(result.success ? lang("检查完成", "Checks completed") : lang("检查未完成", "Check incomplete"))
                                .font(.headline)
                            OutputText(value: result.output).frame(height: 210)
                                .background(colors.grouped, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    DisclosureGroup(isExpanded: $advanced) {
                        HStack(spacing: 10) {
                            TerminalLink(title: lang("AI 工具", "AI clients"), symbol: "curlybraces", arguments: ["ai"])
                            TerminalLink(title: lang("镜像管理", "Mirrors"), symbol: "network", arguments: ["mirror"])
                            TerminalLink(title: lang("系统优化", "Optimize"), symbol: "slider.horizontal.3", arguments: ["optimize"])
                        }
                        .frame(height: 82)
                    } label: {
                        HStack(spacing: 14) {
                            Text(lang("高级工具", "Advanced tools")).font(.system(size: 16, weight: .semibold))
                            Text(lang("AI 工具、镜像管理、系统优化", "AI clients, mirrors and system optimization"))
                                .font(.system(size: 14)).foregroundStyle(colors.secondary)
                        }
                    }
                    .padding(15)
                    .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(colors.divider).allowsHitTesting(false) }
                    .accessibilityIdentifier("tools.advanced")
                    Button { help = true } label: {
                        HStack(spacing: 14) {
                            Label(lang("使用指南", "Getting started"), systemImage: "book")
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(colors.action)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(colors.secondary)
                        }
                        .padding(.horizontal, 16).frame(height: 46)
                    }
                    .buttonStyle(HoverStyle())
                    .background(colors.grouped, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityIdentifier("tools.guide")
                }
                .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 25)
            }
        }
        .sheet(isPresented: $help) { GettingStarted() }
        .onDisappear { cancel() }
    }

    private var summary: some View {
        HStack(spacing: 18) {
            Image(systemName: "stethoscope").font(.system(size: 39, weight: .medium))
                .foregroundStyle(colors.violet)
                .frame(width: 76, height: 76)
                .background(colors.violet.opacity(0.17), in: RoundedRectangle(cornerRadius: 20))
            VStack(alignment: .leading, spacing: 7) {
                Text(lang("环境诊断", "Diagnostics")).font(.system(size: 22, weight: .bold))
                if model.lastCheck != nil, let time = model.lastCheckDate {
                    Text(lang("上次检查 ", "Last checked ") + time.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(colors.secondary)
                } else {
                    Text(lang("检查 Homebrew、缓存和网络连通性", "Check Homebrew, caches and network access"))
                        .foregroundStyle(colors.secondary)
                }
            }
            Spacer()
            if pending != nil {
                Button(lang("取消", "Cancel"), action: cancel).accessibilityIdentifier("tools.cancel")
            } else {
                Button(model.lastCheck == nil ? lang("运行诊断", "Run checks") : lang("重新检查", "Recheck"), action: diagnose)
                    .buttonStyle(PrimaryStyle()).accessibilityIdentifier("tools.diagnose")
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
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

private struct Diagnostics: View {
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    let checks: [DiagnosticCheck]

    var body: some View {
        let issues = checks.filter(\.needsAttention)
        if !issues.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(colors.orange)
                    Text(lang("有 \(issues.count) 项需要处理", issues.count == 1 ? "1 needs attention" : "\(issues.count) need attention"))
                        .font(.system(size: 18, weight: .semibold))
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(issues) { issue in
                        if issue.id != issues.first?.id { Rule() }
                        HStack {
                            Label(issue.title, systemImage: symbol(issue)).fontWeight(.semibold)
                            Spacer()
                            Text(issue.status == "FAIL" ? lang("失败", "Failed") : lang("警告", "Warning"))
                                .foregroundStyle(colors.dark ? colors.orange : Color(rgb: 0x985010))
                        }
                        .frame(minHeight: 42)
                        if !issue.detail.isEmpty {
                            Text(verbatim: issue.detail)
                                .font(.system(size: 14)).foregroundStyle(colors.secondary)
                                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .background(colors.orange.opacity(0.095), in: RoundedRectangle(cornerRadius: 11))
            }
        }
        group(checks.filter { $0.status == "OK" }, passed: true)
        group(checks.filter { $0.status != "OK" && !$0.needsAttention }, passed: false)
    }

    @ViewBuilder
    private func group(_ rows: [DiagnosticCheck], passed: Bool) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(passed ? lang("已通过", "Passed") : lang("已跳过", "Skipped"))
                        .font(.system(size: 18, weight: .semibold))
                    Text(String(rows.count)).foregroundStyle(colors.secondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { item in
                        if item.id != rows.first?.id { Rule() }
                        HStack {
                            Label(item.title, systemImage: symbol(item))
                            Spacer()
                            Label(passed ? lang("正常", "OK") : lang("跳过", "Skipped"),
                                  systemImage: passed ? "checkmark.circle" : "minus.circle")
                                .foregroundStyle(passed ? colors.action : colors.secondary)
                        }
                        .frame(minHeight: 42)
                        .help(item.detail)
                    }
                }
                .padding(.horizontal, 16)
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(colors.divider) }
            }
        }
    }

    private func symbol(_ item: DiagnosticCheck) -> String {
        switch item.id {
        case "Homebrew API", "Homebrew registry", "network": "wifi"
        case "dependency: brew", "Homebrew prefix", "Homebrew doctor": "cube"
        case "mactools catalog cache", "Homebrew cache path", "cache": "square.3.layers.3d"
        case "platform / architecture", "Homebrew prefix / CPU": "cpu"
        case "Homebrew list: cask": "square.grid.2x2"
        default: "terminal"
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
    @ViewState private var confirm = false

    var body: some View {
        Button {
            confirm = true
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
        .alert(title, isPresented: $confirm) {
            Button(lang("取消", "Cancel"), role: .cancel) {}
            Button(lang("打开终端", "Open Terminal")) { model.terminal(arguments) }
        } message: {
            Text(lang("此高级工具需要在终端中交互操作。是否继续？",
                      "This advanced tool requires an interactive Terminal session. Continue?"))
        }
        .buttonStyle(HoverStyle())
        .padding(7)
        .background(colors.grouped, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("terminal." + arguments.joined(separator: "."))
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
                      detail: lang("点击更新即在后台执行。更新期间可继续点击其他软件旁的“更新”，点击右上角查看结果或移出等待中的批次。此功能需要 Homebrew。",
                                   "Updates start in the background. Click Update on other packages to update them in turn. Click the top-right status to see results or remove waiting batches. Requires Homebrew."))
            GuideItem(symbol: "trash", topic: lang("卸载应用", "Remove an app"),
                      detail: lang("在卸载页选择应用，默认保留个人数据。需要清理残留时再开启扫描，确认前逐项检查路径。",
                                   "Select an app in Uninstall. Personal files are kept by default. Enable Scan leftovers only if needed and review the paths."))
            GuideItem(symbol: "paintbrush", topic: lang("清理空间", "Free up space"),
                      detail: lang("勾选项目后先扫描估算大小，再查看清理计划。扫描不会删除文件。扩展扫描可能请求额外权限。",
                                   "Select categories and scan for estimates. Scanning removes nothing. Review before cleaning. Extended scans may request access."))
            GuideItem(symbol: "waveform.path.ecg", topic: lang("检查运行情况", "Check performance"),
                      detail: lang("在监控页双击进程查看详情。不确定进程用途时，请勿结束它。工具页可检查网络和软件环境。",
                                   "Double-click a process in Monitor for details. Avoid quitting unfamiliar processes. Tools checks network and software setup."))
            HStack {
                Spacer()
                Button(lang("知道了", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 510)
    }
}
