import SwiftUI

extension RunningProcess {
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
    @ViewState private var order = [KeyPathComparator(\RunningProcess.cpu, order: .reverse)]

    private var monitor: MonitorModel { model.monitor }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 12) {
                Heading(lang("实时监控", "Live monitor")) {
                    DataWarning(errors: monitor.current?.errors ?? [])
                    Text(monitor.paused ? lang("已暂停", "Paused") :
                            model.preferences.intervalLabel(model.preferences.interval))
                        .foregroundStyle(colors.secondary)
                    IconButton(monitor.paused ? lang("继续", "Resume") : lang("暂停", "Pause"),
                               monitor.paused ? "play.fill" : "pause.fill") {
                        monitor.paused.toggle()
                    }
                    .accessibilityIdentifier("monitor.pause")
                    .disabled(monitor.current == nil || monitor.error != nil)
                }
                if let error = monitor.error {
                    Placeholder(title: lang("采样中断", "Sampling stopped"),
                                symbol: "exclamationmark.triangle", detail: error, retry: model.reload)
                } else {
                    HStack(spacing: 0) {
                        graph("CPU", monitor.current?.cpu, \.cpu, colors.blue)
                        Rule(vertical: true).padding(.vertical, 8)
                        graph("GPU", monitor.current?.gpu, \.gpu, colors.violet)
                        Rule(vertical: true).padding(.vertical, 8)
                        graph(lang("内存", "Memory"), monitor.current?.memoryPercent, \.memory, colors.orange)
                    }
                    .padding(.horizontal, -12)
                }
            }
            .frame(minHeight: 178, idealHeight: 190, maxHeight: 222)
            .padding(.horizontal, 21)
            .padding(.vertical, 15)
            .panelCard()
            if monitor.error != nil {
                Placeholder(title: lang("无法读取进程列表", "Process list unavailable"),
                            symbol: "list.bullet.rectangle").panelCard()
            } else if let snapshot = monitor.current {
                processTable(snapshot.processes)
            } else {
                Placeholder(title: lang("正在读取进程", "Loading processes")).panelCard()
            }
        }
        .sheet(item: $inspecting) { ProcessInspector(item: $0) }
        .sheet(item: $stopping) { StopProcess(item: $0) }
        .onDisappear { monitor.paused = false }
    }

    private func graph(_ title: String, _ value: Double?, _ key: KeyPath<HistoryPoint, Double?>,
                       _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(Metric.percent(value)).font(.system(size: 34, weight: .bold))
            Trend(samples: monitor.history, metric: key, color: color).frame(minHeight: 36)
        }
        .padding(.horizontal, 15)
    }

    private func processTable(_ processes: [RunningProcess]) -> some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = processes.filter { $0.matches(search) }.sorted(using: order)
        let current = rows.first { $0.id == selection }
        return VStack(spacing: 12) {
            Heading(lang("进程", "Processes") + " \(rows.count)") {
                SearchField(lang("进程名、PID 或用户", "Name, PID or user"), query: $query, id: "monitor.search")
                    .frame(maxWidth: 320)
                IconButton(lang("进程详情", "Process info"), "info.circle") { inspecting = current }
                    .accessibilityIdentifier("monitor.info")
                    .disabled(current == nil)
                IconButton(lang("结束进程…", "End process…"), "stop.circle") { stopping = current }
                    .accessibilityIdentifier("monitor.terminate")
                    .disabled(current?.canStop != true)
            }
            .padding(.horizontal, 8)
            Table(rows, selection: $selection, sortOrder: $order) {
                TableColumn(lang("进程名称", "Process"), value: \.name) { row in
                    HStack(spacing: 9) {
                        ProcessIcon(pid: row.pid)
                        Text(verbatim: row.name).lineLimit(1).truncationMode(.middle).help(row.name)
                    }
                }.width(min: 162, ideal: 210)
                TableColumn("PID", value: \.pid) { Text(verbatim: String($0.pid)) }.width(min: 57, ideal: 61)
                TableColumn("CPU %", value: \.cpu) { Text(verbatim: String(format: "%.1f%%", $0.cpu)) }
                    .width(min: 68, ideal: 76)
                TableColumn(lang("内存", "Memory"), value: \.rss) {
                    Text(verbatim: Metric.size($0.rss, binary: true))
                }.width(min: 92, ideal: 96)
                TableColumn(lang("线程", "Threads"), value: \.threads) { Text(verbatim: String($0.threads)) }
                    .width(min: 62, ideal: 66)
                TableColumn(lang("用户", "User"), value: \.user).width(min: 74, ideal: 88)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .font(.system(size: 14))
            .monospacedDigit()
            .environment(\.defaultMinListRowHeight, 33)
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
        }
        .padding(13)
        .panelCard()
    }
}

private struct ProcessIcon: View {
    let pid: Int
    @ViewState private var icon: NSImage?

    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable() }
            else { Image(systemName: "app.dashed") }
        }
        .frame(width: 20, height: 20)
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
            Heading(item.name) { ProcessIcon(pid: item.pid) }
            HStack {
                Text(verbatim: "PID \(item.pid)     PPID \(item.ppid)")
                Spacer()
                Text(item.user)
            }
            .textSelection(.enabled)
            Rule()
            HStack {
                Text(verbatim: String(format: "CPU %.1f%%", item.cpu))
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
                Toggle(lang("强制退出 (SIGKILL)", "Force quit (SIGKILL)"), isOn: $force)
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
