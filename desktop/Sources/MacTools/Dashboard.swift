import SwiftUI

struct Dashboard: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 580
            let spacing: CGFloat = compact ? 14 : 18
            VStack(spacing: spacing) {
                if let error = model.monitor.error {
                    Placeholder(title: lang("无法读取系统状态", "System data unavailable"),
                                symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
                        .panelCard()
                } else if let data = model.monitor.current {
                    HStack(spacing: spacing) {
                        SystemLoad(snapshot: data, history: model.monitor.history, compact: compact)
                            .frame(width: (proxy.size.width - spacing) * 0.62)
                            .panelCard()
                        CapacitySummary(snapshot: data, compact: compact)
                            .panelCard()
                    }
                } else {
                    Placeholder(title: lang("正在读取系统状态", "Reading system data")).panelCard()
                }
                shortcuts
                    .frame(height: compact ? 91 : 106)
                    .panelCard()
            }
        }
    }

    private var shortcuts: some View {
        HStack(spacing: 0) {
            shortcut(.software, "arrow.down.to.line", lang("软件更新", "Updates"), updateLabel)
            Rule(vertical: true).padding(.vertical, 9)
            shortcut(.clean, "paintbrush", lang("系统清理", "Cleanup"), cleanupLabel)
            Rule(vertical: true).padding(.vertical, 9)
            shortcut(.tools, "stethoscope", lang("环境诊断", "Diagnostics"), diagnosisLabel)
        }
        .padding(10)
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
        return result.success ? lang("检查完成", "Check completed") : lang("查看结果", "See report")
    }

    private func shortcut(_ page: Page, _ symbol: String, _ title: String, _ subtitle: String) -> some View {
        Button {
            model.navigate(to: page)
        } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 26)).frame(width: 32)
                    .foregroundStyle(colors.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 18, weight: .semibold))
                    Text(subtitle).font(.system(size: 14)).foregroundStyle(colors.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(colors.secondary)
            }
            .padding(.horizontal, 18)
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

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            HStack(spacing: 12) {
                Image(systemName: "apple.logo").font(.system(size: 26))
                Text(snapshot.model).font(.system(size: 21, weight: .bold))
                Rule(vertical: true).frame(height: 20).padding(.horizontal, 4)
                Text(snapshot.brand).font(.system(size: 16)).foregroundStyle(colors.secondary)
                Spacer(minLength: 0)
                DataWarning(errors: snapshot.errors)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            Rule()
            HStack {
                Text(lang("系统负载", "System load")).font(.system(size: 19, weight: .semibold))
                Spacer()
                Text(windowLabel).foregroundStyle(colors.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Metric.percent(snapshot.cpu))
                    .font(.system(size: compact ? 46 : 54, weight: .bold))
                Text("CPU").font(.system(size: 21, weight: .medium)).foregroundStyle(colors.secondary)
            }
            Trend(samples: history, metric: \.cpu, color: colors.blue, grid: true)
                .frame(minHeight: 42)
            Rule()
            HStack(spacing: 21) {
                rate(lang("下载速度", "Download"), "arrow.down.to.line", snapshot.download, \.download, colors.blue)
                Rule(vertical: true)
                rate(lang("上传速度", "Upload"), "arrow.up.to.line", snapshot.upload, \.upload, colors.violet)
            }
            .frame(height: compact ? 88 : 101)
        }
        .padding(.horizontal, compact ? 21 : 25)
        .padding(.vertical, compact ? 17 : 22)
    }

    private var windowLabel: String {
        let duration = history.visibleSeconds
        if duration < 2 { return lang("实时", "Live") }
        return lang("近 \(duration) 秒", "Last \(duration) seconds")
    }

    private func rate(_ title: String, _ symbol: String, _ value: Double?,
                      _ metric: KeyPath<HistoryPoint, Double?>, _ color: Color) -> some View {
        let parts = Metric.rate(value).split(separator: " ", maxSplits: 1)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: symbol).foregroundStyle(colors.dark ? color : colors.secondary)
                Text(title).fontWeight(.semibold)
            }
            .font(.system(size: 16))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(parts[0])).font(.system(size: compact ? 26 : 32, weight: .bold))
                if parts.count > 1 {
                    Text(String(parts[1])).font(.system(size: compact ? 18 : 20)).foregroundStyle(colors.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Trend(samples: history, metric: metric, color: color, percentage: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(snapshot.interface)
    }
}

private struct CapacitySummary: View {
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let snapshot: MonitorSnapshot
    let compact: Bool

    var body: some View {
        VStack(spacing: 0) {
            capacity(lang("内存", "Memory"), "memorychip", snapshot.memoryUsed, snapshot.memoryTotal,
                     snapshot.memoryPercent, colors.orange, binary: true)
            Rule()
            capacity(lang("磁盘空间", "Disk space"), "internaldrive", snapshot.diskUsed, snapshot.diskTotal,
                     snapshot.diskPercent, colors.violet)
        }
        .padding(.horizontal, compact ? 21 : 25)
    }

    private func capacity(_ title: String, _ symbol: String, _ used: Int64?, _ total: Int64?,
                          _ percent: Double?, _ color: Color, binary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 23))
                Text(title).font(.system(size: 19, weight: .semibold))
            }
            Text(Metric.percent(percent)).font(.system(size: compact ? 46 : 54, weight: .bold))
            GeometryReader { proxy in
                Capsule()
                    .fill(colors.dark ? Color(white: 0.31) : Color(white: 0.92))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: proxy.size.width * (percent ?? 0) / 100)
                    }
            }
            .frame(height: 10)
            HStack(spacing: 6) {
                Text(lang("已用 ", "Used ") + Metric.size(used, binary: binary))
                Spacer(minLength: 0)
                Text(lang("共 ", "Total ") + Metric.size(total, binary: binary))
            }
            .foregroundStyle(colors.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
