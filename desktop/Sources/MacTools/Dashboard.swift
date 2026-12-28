import SwiftUI

struct Dashboard: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 680
            let data = model.monitor.current
            VStack(spacing: 0) {
                PageToolbar(title: data?.model ?? lang("总览", "Overview"), symbol: "apple.logo") {
                    if let data {
                        Text(data.brand).font(.system(size: 15)).foregroundStyle(colors.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        DataWarning(errors: data.errors)
                    }
                    Spacer(minLength: 0)
                }
                VStack(spacing: compact ? 14 : 20) {
                    if let error = model.monitor.error {
                        Placeholder(title: lang("无法读取系统状态", "System data unavailable"),
                                    symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
                    } else if let data {
                        SystemLoad(snapshot: data, history: model.monitor.history, compact: compact)
                        Rule()
                        CapacitySummary(snapshot: data, compact: compact)
                        Rule()
                    } else {
                        Placeholder(title: lang("正在读取系统状态", "Reading system data"))
                    }
                    VStack(spacing: 0) {
                        shortcut(.software, "arrow.down.to.line", colors.blue, lang("软件更新", "Updates"), updateLabel)
                        Rule().padding(.leading, 58)
                        shortcut(.clean, "paintbrush.fill", colors.violet, lang("系统清理", "Cleanup"), cleanupLabel)
                        Rule().padding(.leading, 58)
                        shortcut(.tools, "stethoscope", colors.orange, lang("环境诊断", "Diagnostics"), diagnosisLabel)
                    }
                    .frame(height: compact ? 128 : 146)
                    .background(colors.grouped, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal, 24)
                .padding(.top, compact ? 4 : 12)
                .padding(.bottom, compact ? 18 : 24)
            }
        }
    }

    private var updateLabel: String {
        guard let count = model.updates?.count else { return lang("检查更新", "Check for updates") }
        return count == 0 ? lang("暂无可用更新", "No updates available") : lang("\(count) 个可用更新", "\(count) available")
    }

    private var cleanupLabel: String {
        guard let size = model.scannedSize else { return lang("选择扫描项目", "Select items") }
        return lang("上次扫描 ", "Last scan ") + Metric.size(size)
    }

    private var diagnosisLabel: String {
        guard let result = model.lastCheck else { return lang("检查环境", "Inspect system") }
        if let count = result.checks?.filter(\.needsAttention).count, count > 0 {
            return lang("\(count) 项需要处理", count == 1 ? "1 needs attention" : "\(count) need attention")
        }
        return result.success ? lang("检查完成", "Check completed") : lang("查看结果", "See report")
    }

    private func shortcut(_ page: Page, _ symbol: String, _ tint: Color,
                          _ title: String, _ subtitle: String) -> some View {
        Button { model.navigate(to: page) } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                    .frame(width: 29, height: 29)
                    .foregroundStyle(.white)
                    .background(tint.gradient, in: Circle())
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                Text(subtitle).font(.system(size: 14)).foregroundStyle(colors.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(colors.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(HoverStyle())
        .accessibilityIdentifier("dashboard." + page.id)
    }
}

private struct SystemLoad: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let snapshot: MonitorSnapshot
    let history: [HistoryPoint]
    let compact: Bool

    private var memory: String {
        let used = Metric.size(snapshot.memoryUsed, binary: true)
        let total = Metric.size(snapshot.memoryTotal, binary: true)
        return used + " / " + total
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            Text(lang("系统负载", "System load"))
                .font(.system(size: 15, weight: .medium)).foregroundStyle(colors.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Metric.percent(snapshot.cpu))
                    .font(.system(size: compact ? 38 : 44, weight: .bold))
                Text("CPU").font(.system(size: 19, weight: .medium))
                Spacer()
                Text(history.windowLabel(lang)).font(.system(size: 14)).foregroundStyle(colors.secondary)
            }
            Trend(samples: history, metric: \.cpu, color: colors.blue, grid: true)
                .frame(minHeight: 50)
            HStack(spacing: 20) {
                metric("GPU", "cpu", Metric.percent(snapshot.gpu))
                Rule(vertical: true)
                metric(lang("内存", "Memory"), "memorychip", memory)
                Rule(vertical: true)
                metric(lang("下载", "Download"), "arrow.down.to.line", Metric.rate(snapshot.download))
                    .help(snapshot.interface)
                Rule(vertical: true)
                metric(lang("上传", "Upload"), "arrow.up.to.line", Metric.rate(snapshot.upload))
                    .help(snapshot.interface)
            }
            .frame(height: compact ? 48 : 56)
            .padding(.top, compact ? 6 : 10)
        }
    }

    private func metric(_ title: String, _ symbol: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .medium)).foregroundStyle(colors.secondary)
            Text(value).font(.system(size: compact ? 18 : 21, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.65).help(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CapacitySummary: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let snapshot: MonitorSnapshot
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            HStack {
                Image(systemName: "internaldrive").font(.system(size: 23))
                Text(lang("磁盘空间", "Disk space")).font(.system(size: 19, weight: .semibold))
                Spacer()
                Text(lang("共 ", "Total ") + Metric.size(snapshot.diskTotal)).foregroundStyle(colors.secondary)
            }
            GeometryReader { proxy in
                let width = proxy.size.width * (snapshot.diskPercent ?? 0) / 100
                Capsule().fill(colors.highlight)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(colors.blue)
                            .frame(width: width)
                            .overlay {
                                if width > 58 {
                                    Text(Metric.percent(snapshot.diskPercent))
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(colors.dark ? Color.black : .white)
                                }
                            }
                    }
                    .clipShape(Capsule())
            }
            .frame(height: compact ? 21 : 26)
            HStack(spacing: 36) {
                legend(colors.blue, lang("已用 ", "Used ") + Metric.size(snapshot.diskUsed))
                legend(colors.highlight, lang("可用 ", "Available ") + Metric.size(snapshot.diskFree))
            }
        }
    }

    private func legend(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 11, height: 11)
            Text(label).font(.system(size: 14)).foregroundStyle(colors.secondary)
        }
    }
}

struct DataWarning: View {
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var visible = false
    let errors: [String]

    var body: some View {
        if !errors.isEmpty {
            Button {
                visible = true
            } label: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(colors.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(lang("部分指标不可用", "Some metrics unavailable"))
            .help(errors.joined(separator: "\n"))
            .popover(isPresented: $visible) {
                OutputText(value: errors.joined(separator: "\n")).frame(width: 354, height: 134)
            }
        }
    }
}
