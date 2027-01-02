import SwiftUI

extension RunningProcess {
    var sortableCPU: Double { cpu ?? -1 }
    var canInspect: Bool { pid > 0 && started.count == 2 && started[0] > 0 && (0..<1_000_000).contains(started[1]) }
    var canStop: Bool {
        let own = Int(ProcessInfo.processInfo.processIdentifier)
        return canInspect && pid > 1 && pid != own && ppid != own
    }
    var identity: [String] { [String(pid)] + started.map(String.init) }

    func matches(_ search: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search)
            || user.localizedCaseInsensitiveContains(search) || String(pid).contains(search)
    }
}

struct MonitorPage: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @ViewState private var query = ""
    @ViewState private var selection: String?
    @ViewState private var inspecting: RunningProcess?
    @ViewState private var stopping: RunningProcess?
    @ViewState private var order = [KeyPathComparator(\RunningProcess.sortableCPU, order: .reverse)]

    private var monitor: MonitorModel { model.monitor }

    @Environment(\.workspace) private var workspace
    @ViewState private var metric = MonitorMetric.cpu

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar(title: lang("实时监控", "Monitor")) {
                intervalMenu
                Spacer(minLength: 0)
                Segments(choices: MonitorMetric.allCases, selection: $metric,
                         label: { $0.title(lang) }, identifier: { "monitor.metric." + $0.rawValue })
                    .frame(width: lang == .en ? 292 : 254)
                Spacer(minLength: 0)
                IconButton(monitor.paused ? lang("继续", "Resume") : lang("暂停", "Pause"),
                           monitor.paused ? "play.fill" : "pause.fill") {
                    monitor.paused.toggle()
                }
                .accessibilityIdentifier("monitor.pause")
                .disabled(monitor.current == nil || monitor.error != nil)
                .background(colors.grouped, in: Circle())
                let compact = workspace.compact || workspace.width < 835 || model.updating
                SearchField(lang("搜索进程", "Search processes"), query: $query, id: "monitor.search", compact: compact)
                    .frame(width: compact ? 34 : min(204, workspace.width * 0.205))
            }
            if let error = monitor.error {
                Placeholder(title: lang("采样中断", "Sampling stopped"),
                            symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
            } else if let snapshot = monitor.current {
                processTable(snapshot.processes)
                let history = (metric == .network || metric == .disk)
                    ? monitor.deviceHistory(network: metric == .network) : monitor.history
                MonitorGraph(metric: metric, snapshot: snapshot, history: history)
                    .frame(height: 158)
                    .padding(.horizontal, 16).padding(.bottom, 16)
            } else {
                Placeholder(title: lang("正在读取进程", "Loading processes"))
            }
        }
        .sheet(item: $inspecting) { ProcessInspector(item: $0) }
        .sheet(item: $stopping) { StopProcess(item: $0) }
        .onChange(of: metric) {
            if metric == .cpu { order = [KeyPathComparator(\RunningProcess.sortableCPU, order: .reverse)] }
            if metric == .memory { order = [KeyPathComparator(\RunningProcess.rss, order: .reverse)] }
        }
        .onDisappear { monitor.paused = false }
    }

    private var intervalMenu: some View {
        Menu {
            ForEach(model.preferences.intervalChoices, id: \.self) { amount in
                Button { model.preferences.interval = amount } label: {
                    if model.preferences.interval == amount {
                        Label(model.preferences.intervalLabel(amount), systemImage: "checkmark")
                    } else {
                        Text(model.preferences.intervalLabel(amount))
                    }
                }
            }
        } label: {
            let value = model.preferences.interval.formatted(.number.precision(.fractionLength(0...1)))
            Text(monitor.paused ? lang("已暂停", "Paused") : value + lang(" 秒", " s"))
                .foregroundStyle(colors.secondary)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel(lang("刷新间隔", "Refresh interval"))
        .accessibilityIdentifier("monitor.interval")
    }

    private func processTable(_ processes: [RunningProcess]) -> some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows = processes.filter { $0.matches(search) }.sorted(using: order)
        if order.first?.keyPath == \RunningProcess.sortableCPU, rows.first?.cpu == nil {
            rows = rows.filter { $0.cpu != nil } + rows.filter { $0.cpu == nil }
        }
        let current = rows.first { $0.id == selection }
        return VStack(spacing: 2) {
            Table(rows, selection: $selection, sortOrder: $order) {
                TableColumn(lang("进程名称", "Process"), value: \.name) { row in
                    HStack(spacing: 9) {
                        ProcessIcon(pid: row.pid, name: row.name)
                        Text(verbatim: row.name).lineLimit(1).truncationMode(.middle).help(row.name)
                    }
                }.width(min: 162, ideal: 210)
                TableColumn("CPU %", value: \.sortableCPU) { Text(verbatim: $0.cpu.map { String(format: "%.1f%%", $0) } ?? "—") }
                    .width(min: 68, ideal: 76)
                TableColumn(lang("内存", "Memory"), value: \.rss) {
                    Text(verbatim: Metric.size($0.rss, binary: true))
                }.width(min: 92, ideal: 96)
                TableColumn(lang("线程", "Threads"), value: \.threads) { Text(verbatim: String($0.threads)) }
                    .width(min: 62, ideal: 66)
                TableColumn("PID", value: \.pid) { Text(verbatim: String($0.pid)) }.width(min: 57, ideal: 61)
                TableColumn(lang("用户", "User"), value: \.user).width(min: 74, ideal: 88)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .scrollContentBackground(.hidden)
            .font(.system(size: 14))
            .monospacedDigit()
            .environment(\.defaultMinListRowHeight, 32)
            .accessibilityIdentifier("monitor.processes")
            .contextMenu(forSelectionType: String.self) { ids in
                if let row = rows.first(where: { ids.contains($0.id) }) {
                    Button(lang("进程详情", "Process info")) { inspecting = row }
                    Button(lang("结束进程…", "End process…")) { stopping = row }
                        .disabled(!row.canStop)
                }
            } primaryAction: { ids in
                inspecting = rows.first { ids.contains($0.id) }
            }
            .overlay {
                if rows.isEmpty {
                    Text(search.isEmpty ? lang("暂无进程", "No process data") :
                            lang("没有匹配的进程", "No matches"))
                        .foregroundStyle(colors.secondary)
                }
            }

            HStack(spacing: 8) {
                Text(lang("\(rows.count) 个进程", rows.count == 1 ? "1 process" : "\(rows.count) processes")).foregroundStyle(colors.secondary)
                DataWarning(errors: monitor.current?.errors ?? [])
                Spacer(minLength: 0)
                if let current { Text(verbatim: current.name).lineLimit(1).truncationMode(.middle) }
                IconButton(lang("进程详情", "Process info"), "info.circle") { inspecting = current }
                    .accessibilityIdentifier("monitor.info")
                    .disabled(current == nil)
                IconButton(lang("结束进程…", "End process…"), "stop.circle") { stopping = current }
                    .accessibilityIdentifier("monitor.terminate")
                    .disabled(current?.canStop != true)
            }
            .padding(.horizontal, 10)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

private enum MonitorMetric: String, CaseIterable {
    case cpu, memory, disk, network

    func title(_ lang: Language) -> String {
        switch self {
        case .cpu: "CPU"
        case .memory: lang("内存", "Memory")
        case .disk: lang("磁盘", "Disk")
        case .network: lang("网络", "Network")
        }
    }
}

private struct MonitorGraph: View {
    @Environment(DesktopModel.self) private var model

    private var deviceMenu: some View {
        let net = metric == .network
        let devices = (net ? snapshot.interfaces : snapshot.disks) ?? [:]
        let active = net ? snapshot.interface : (snapshot.disk ?? "")
        let selected = net ? model.monitor.network : model.monitor.drive
        return Menu {
            ForEach([""] + devices.keys.sorted(), id: \.self) { key in
                Button {
                    if net { model.monitor.network = key } else { model.monitor.drive = key }
                } label: {
                    let title = key.isEmpty ? lang("自动选择", "Automatic") : key
                    if selected == key { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            Text((selected.isEmpty ? lang("自动 · ", "Auto · ") : "") + (active.isEmpty ? "—" : active))
        }
        .menuStyle(.borderlessButton).fixedSize().disabled(devices.isEmpty)
        .accessibilityIdentifier(net ? "monitor.interface" : "monitor.disk")
    }

    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    let metric: MonitorMetric
    let snapshot: MonitorSnapshot
    let history: [HistoryPoint]

    private struct Series {
        let title: String
        let value: String
        let key: KeyPath<HistoryPoint, Double?>
    }

    private var series: (Series, Series?) {
        switch metric {
        case .cpu:
            (Series(title: "CPU", value: Metric.percent(snapshot.cpu), key: \.cpu),
             Series(title: "GPU", value: Metric.percent(snapshot.gpu), key: \.gpu))
        case .memory:
            (Series(title: lang("内存使用率", "Memory usage"), value: Metric.percent(snapshot.memoryPercent), key: \.memory), nil)
        case .disk:
            (Series(title: lang("读取", "Read"), value: Metric.rate(snapshot.diskRead), key: \.diskRead),
             Series(title: lang("写入", "Write"), value: Metric.rate(snapshot.diskWrite), key: \.diskWrite))
        case .network:
            (Series(title: lang("下载", "Download"), value: Metric.rate(snapshot.download), key: \.download),
             Series(title: lang("上传", "Upload"), value: Metric.rate(snapshot.upload), key: \.upload))
        }
    }

    var body: some View {
        let (primary, secondary) = series
        let percentage = metric == .cpu || metric == .memory
        let ceiling = percentage ? 100 : scale(primary, secondary)
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(primary.value).font(.system(size: 30, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.65)
                legend(colors.blue, primary.title)
                if let secondary {
                    legend(colors.violet, secondary.title + "  " + secondary.value)
                } else {
                    Text(Metric.size(snapshot.memoryUsed, binary: true) + " / " + Metric.size(snapshot.memoryTotal, binary: true))
                        .font(.callout).foregroundStyle(colors.secondary).lineLimit(1)
                }
            }
            .frame(width: 155, alignment: .leading)
            Rule(vertical: true)
            VStack(spacing: 5) {
                HStack {
                    Text(percentage ? "100%" : Metric.rate(ceiling))
                    Spacer()
                    if percentage { Text(lang("全机", "System")) } else { deviceMenu }
                    Text("· " + (history.isEmpty ? lang("等待采样", "Waiting") : history.windowLabel(lang)))
                }
                .font(.system(size: 12)).foregroundStyle(colors.secondary)
                ZStack {
                    Trend(samples: history, metric: primary.key, color: colors.blue, grid: true, maximum: ceiling)
                    if let secondary {
                        Trend(samples: history, metric: secondary.key, color: colors.violet, maximum: ceiling)
                    }
                }
            }
        }
        .padding(16)
        .background(colors.grouped, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(colors.divider, lineWidth: 0.5) }
    }

    private func scale(_ primary: Series, _ secondary: Series?) -> Double {
        let keys = [primary.key, secondary?.key].compactMap { $0 }
        let highest = history.flatMap { sample in keys.compactMap { sample[keyPath: $0] } }.filter(\.isFinite).max()
        return max(1, (highest ?? 0) * 1.1)
    }

    private func legend(_ tint: Color, _ title: String) -> some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 11, height: 11)
            Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.78)
        }
    }
}

private struct ProcessIcon: View {
    let pid: Int
    let name: String
    @ViewState private var icon: NSImage?

    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable() }
            else { InitialIcon(name: name) }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
        .task(id: pid) {
            icon = pid_t(exactly: pid).flatMap { NSRunningApplication(processIdentifier: $0)?.icon }
        }
    }
}

private struct ProcessInspector: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    let item: RunningProcess
    @ViewState private var command: String?
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Heading(item.name) { ProcessIcon(pid: item.pid, name: item.name) }
            HStack {
                Text(verbatim: "PID \(item.pid)     PPID \(item.ppid)")
                Spacer()
                Text(item.user)
            }
            .textSelection(.enabled)
            Rule()
            HStack {
                Text(verbatim: item.cpu.map { String(format: "CPU %.1f%%", $0) } ?? "CPU —")
                Spacer()
                Text(Metric.size(item.rss, binary: true) + " RSS")
                Spacer()
                Text(lang("线程 ", "Threads ") + String(item.threads))
            }
            Text(lang("启动命令", "Command")).font(.headline)
            Group {
                if let text = error ?? command {
                    OutputText(value: text)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 130)
            .background(colors.background, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Spacer()
                Button(lang("完成", "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("monitor.info.done")
            }
        }
        .padding(23)
        .frame(width: 545)
        .task {
            guard item.canInspect else {
                error = lang("无法验证进程身份。", "Process identity unavailable.")
                return
            }
            let bridge = Bridge(language: lang.rawValue)
            defer { bridge.cancel() }
            do {
                command = try await bridge.request(["detail"] + item.identity, as: String.self)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct StopProcess: View {
    @Environment(DesktopModel.self) private var model
    @Environment(\.language) private var lang
    @Environment(\.dismiss) private var dismiss
    let item: RunningProcess
    @ViewState private var force = false
    @ViewState private var result: ActionResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(lang("结束进程", "End process")).font(.title2.bold())
            Text(verbatim: "\(item.name)  ·  PID \(item.pid)  ·  \(item.user)").textSelection(.enabled)
            if let result {
                Text(result.success ? lang("信号已发送", "Signal sent") : lang("操作失败", "Request failed"))
                    .font(.headline)
                OutputText(value: result.output).frame(height: 108)
                HStack {
                    Spacer()
                    Button(lang("完成", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
                }
            } else if model.applying {
                ProgressView(lang("正在处理…", "Sending signal…")).frame(maxWidth: .infinity)
            } else {
                Toggle(lang("强制退出", "Force quit"), isOn: $force)
                Text(force
                     ? lang("强制退出会立即中断进程，未保存的更改将丢失。", "Force quit stops the process immediately. Unsaved work will be lost.")
                     : lang("向进程发送 SIGTERM 请求退出。未保存的更改可能丢失。", "Request termination with SIGTERM. Unsaved work may be lost."))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(lang("取消", "Cancel"), role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("monitor.terminate.cancel")
                    Button(force ? lang("强制退出", "Force quit") : lang("退出进程", "Quit process"),
                           role: .destructive) {
                        guard !model.applying, item.canStop else { return }
                        model.applying = true
                        Task { await stop() }
                    }
                    .accessibilityIdentifier("monitor.terminate.confirm")
                    .disabled(!item.canStop)
                }
            }
        }
        .padding(24)
        .frame(width: 452)
        .interactiveDismissDisabled(model.applying)
    }

    private func stop() async {
        let bridge = Bridge(language: lang.rawValue)
        defer { model.applying = false; bridge.cancel() }
        do {
            result = try await bridge.request(["terminate"] + item.identity + [force ? "KILL" : "TERM"],
                                              as: ActionResult.self)
        } catch {
            result = ActionResult(output: error.localizedDescription, success: false)
        }
    }
}
