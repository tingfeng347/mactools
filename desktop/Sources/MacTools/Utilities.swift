import SwiftUI

struct ToolsPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var pending: Bridge?
    @ViewState private var advanced = false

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
            DisclosureGroup(lang("高级工具", "Advanced tools"), isExpanded: $advanced) {
                HStack(spacing: 14) {
                    TerminalLink(title: lang("AI 工具", "AI clients"), symbol: "curlybraces", arguments: ["ai"])
                    TerminalLink(title: lang("镜像管理", "Mirrors"), symbol: "network", arguments: ["mirror"])
                    TerminalLink(title: lang("系统优化", "Optimize"), symbol: "slider.horizontal.3", arguments: ["optimize"])
                }
                .frame(height: 86)
            }
            .padding(14).panelCard()
            .frame(height: advanced ? 148 : 54)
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
        .panelCard()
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
                      detail: lang("在软件管理里搜索名称，勾选要处理的软件。换搜索词后选择仍会保留，可用「只看已选」核对。此功能需要 Homebrew。",
                                   "Search by name in Software. Selections survive searches. Use Show selected to review them. Requires Homebrew."))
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
