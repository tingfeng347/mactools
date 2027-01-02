import Foundation
import Testing
@testable import MacTools

@Test func metricsDistinguishUnavailableAndZero() {
    #expect(Metric.percent(nil) == "—")
    #expect(Metric.percent(.infinity) == "—")
    #expect(Metric.percent(0) == "0%")
    #expect(Metric.size(nil) == "—")
    #expect(Metric.size(-1) == "—")
    #expect(Metric.size(0) == "0 B")
    #expect(Metric.size(11 * 1_073_741_824, binary: true) == "11 GiB")
    #expect(Metric.size(296_700_000_000) == "296.7 GB")
    #expect(Metric.rate(.nan) == "—")
    #expect(Metric.rate(0) == "0 B/s")
    #expect(Metric.rate(2_600_000) == "2.6 MB/s")
    #expect(Metric.load(used: 5, total: 0) == nil)
    #expect(Metric.load(used: 80, total: 64) == 100)
    #expect(Metric.load(used: -1, total: 64) == nil)
    #expect(Metric.sum([17, 20]) == 37)
    #expect(Metric.sum([17, nil]) == nil)
    #expect(Metric.sum([Int64.max, 1]) == nil)
}

private let sample = MonitorSnapshot(
    model: "Mac", brand: "Example", cpu: 12, gpu: nil, memoryUsed: 11, memoryTotal: 16,
    diskUsed: 297, diskTotal: 460, diskFree: 163, download: nil, upload: 2000, diskRead: nil, diskWrite: nil,
    interface: "en0", processes: [], errors: [])

@Test @MainActor func historyHasBoundedCountAndTime() {
    let monitor = MonitorModel()
    for i in 0...240 { monitor.record(sample, now: Double(i) / 2) }
    #expect(monitor.history.count == 121)
    #expect(monitor.history.first?.time == 60)
    #expect(monitor.history.last?.time == 120)
    #expect(monitor.history.visibleSeconds == 60)
    #expect(monitor.history.last?.gpu == nil)
    #expect(monitor.history.last?.memory == 68.75)
    monitor.record(sample, now: 999)
    #expect(monitor.history.count == 1)
    #expect(monitor.history.visibleSeconds == 1)
}

@Test @MainActor func historySupportsMaximumIntervalAndTimerJitter() {
    let monitor = MonitorModel()
    monitor.record(sample, now: 42)
    monitor.record(sample, now: 102.02)
    #expect(monitor.history.count == 2)
    #expect(monitor.history.visibleSeconds == 60)
}

@Test @MainActor func refreshingPausedMonitorResumesAndPageChangesStopLiveSampling() {
    let model = DesktopModel(arguments: ["MacTools", "--page", "monitor", "--language", "zh"])
    model.monitor.paused = true
    #expect(!model.monitor.key(for: model).live)
    model.reload()
    #expect(!model.monitor.paused)
    #expect(model.monitor.key(for: model).live)
    model.navigate(to: .uninstall)
    #expect(!model.monitor.key(for: model).live)
    model.navigate(to: .dashboard)
    #expect(model.monitor.key(for: model).live)
}

@Test func filterAndIdentityUseMoreThanProcessName() {
    let own = Int(ProcessInfo.processInfo.processIdentifier)
    func row(_ pid: Int, ppid: Int = 1, started: [Int] = [100, 10]) -> RunningProcess {
        RunningProcess(pid: pid, ppid: ppid, started: started, name: "Xcode", user: "Demo",
                       cpu: 12.4, rss: 78000, threads: 3)
    }

    let pid = own + 7
    let process = row(pid)
    #expect(process.canStop)
    #expect(process.matches("xCoDE"))
    #expect(process.matches("demo"))
    #expect(process.matches(String(pid)))
    #expect(!process.matches("unrelated"))
    #expect(process.identity == [String(pid), "100", "10"])
    #expect(process.id != row(pid, started: [101, 10]).id)
    #expect(!row(pid, started: []).canStop)
    #expect(!row(pid, started: [0, 10]).canStop)
    #expect(!row(pid, started: [100, 1_000_000]).canStop)
    #expect(!row(0).canStop)
    #expect(!row(1).canStop)
    #expect(!row(own).canStop)
    #expect(!row(pid, ppid: own).canStop)
}

@Test @MainActor func pageAndAppearanceMotionDoesNotRestartLiveSubscription() {
    let model = DesktopModel(arguments: ["--page", "dashboard", "--language", "zh", "--appearance", "dark"])
    let monitor = model.monitor
    let subscribed = monitor.key(for: model)
    for page in [Page.monitor, .dashboard, .monitor] {
        model.navigate(to: page)
        model.preferences.appearance = model.preferences.appearance == .dark ? .light : .dark
        #expect(monitor.key(for: model) == subscribed)
    }

    // Navigation changes the logical destination immediately. No deferred
    // animation callback may reactivate the sampler after the user leaves.
    for page in [Page.uninstall, .settings, .clean, .software, .tools] {
        model.navigate(to: page)
        #expect(model.page == page)
        #expect(!monitor.key(for: model).live)
    }
    #expect(model.refresh == 0)
}

@Test func themeReversalsKeepInkOnTheSameSideOfTheCrossover() {
    let ramp = (0...100).map { Double($0) / 100 }
    let forward = ramp.map(ThemeTransition.usesLightText)
    #expect(forward == Array(ramp.reversed().map(ThemeTransition.usesLightText).reversed()))
    #expect(forward.filter { $0 }.count == 45)
    #expect(!forward[0] && forward[100])
    #expect(zip(forward, forward.dropFirst()).filter { $0 != $1 }.count == 1)
}

@Test @MainActor func manualDeviceSelectionKeepsTrendsSeparate() {
    var first = sample
    first.interfaces = ["en0": DeviceRates(read: 0, write: 0), "en7": DeviceRates(read: 30, write: 40)]
    first.disk = "disk0"
    first.disks = ["disk0": DeviceRates(read: 10, write: 20), "disk2": DeviceRates(read: 50, write: 60)]
    let monitor = MonitorModel()
    monitor.record(first, now: 1)
    monitor.network = "en7"
    #expect(monitor.current?.download == 30)
    #expect(monitor.deviceHistory(network: true).isEmpty)
    #expect(monitor.deviceHistory(network: false).count == 1)
    monitor.drive = "disk2"
    monitor.record(first, now: 2)
    #expect(monitor.current?.diskWrite == 60)
    #expect(monitor.deviceHistory(network: false).count == 1)
    monitor.record(sample, now: 3)
    #expect(monitor.network.isEmpty && monitor.drive.isEmpty)
    #expect(monitor.deviceHistory(network: true).count == 1)
}
