import SwiftUI

enum Metric {
    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.0f%%", value)
    }

    static func size(_ bytes: Int64?, binary: Bool = false) -> String {
        guard let bytes, bytes >= 0 else { return "—" }
        return compact(Double(bytes), binary: binary)
    }

    static func rate(_ bytes: Double?) -> String {
        guard let bytes, bytes.isFinite, bytes >= 0 else { return "—" }
        return compact(bytes) + "/s"
    }

    private static func compact(_ bytes: Double, binary: Bool = false) -> String {
        let units = binary ? ["B", "KiB", "MiB", "GiB", "TiB", "PiB"] : ["B", "KB", "MB", "GB", "TB", "PB"]
        let step: Double = binary ? 1024 : 1000
        var amount = bytes
        var i = 0
        while amount >= step && i + 1 < units.count {
            amount /= step
            i += 1
        }
        let precision = i > 0 && amount.rounded() != amount ? "%.1f" : "%.0f"
        return String(format: precision, amount) + " " + units[i]
    }

    static func load(used: Int64?, total: Int64?) -> Double? {
        guard let used, let total, used >= 0, total > 0 else { return nil }
        return min(100, 100 * Double(used) / Double(total))
    }
}

// History intentionally retains only chart samples, never the process table.
struct HistoryPoint {
    let time: TimeInterval
    let interface, disk: String
    let cpu, memory, gpu, download, upload, diskRead, diskWrite: Double?

    init(_ snapshot: MonitorSnapshot, now: TimeInterval) {
        time = now
        interface = snapshot.interface
        disk = snapshot.disk ?? ""
        cpu = snapshot.cpu
        memory = snapshot.memoryPercent
        gpu = snapshot.gpu
        download = snapshot.download
        upload = snapshot.upload
        diskRead = snapshot.diskRead
        diskWrite = snapshot.diskWrite
    }
}

extension MonitorSnapshot {
    var memoryPercent: Double? { Metric.load(used: memoryUsed, total: memoryTotal) }
    var diskPercent: Double? { Metric.load(used: diskUsed, total: diskTotal) }
}

@MainActor @Observable
final class MonitorModel {
    private var raw: MonitorSnapshot?
    var network = ""
    var drive = ""
    var current: MonitorSnapshot? { raw?.selecting(network: network, drive: drive) }

    func deviceHistory(network isNetwork: Bool) -> [HistoryPoint] {
        let selected = isNetwork ? current?.interface : current?.disk
        let boundary = history.lastIndex { (isNetwork ? $0.interface : $0.disk) != selected }
        return Array(history.dropFirst((boundary ?? -1) + 1))
    }
    private(set) var history: [HistoryPoint] = []
    private(set) var error: String?
    var paused = false

    @ObservationIgnored private var stream: Bridge?

    struct Subscription: Equatable {
        let interval: Double
        let language: Language
        let refresh: Int
        let live: Bool
    }

    func key(for model: DesktopModel) -> Subscription {
        Subscription(interval: model.preferences.interval, language: model.language,
                     refresh: model.refresh,
                     live: model.live && (model.page != .monitor || !paused))
    }

    func observe(for model: DesktopModel) async {
        guard !Task.isCancelled else { return }
        let subscription = key(for: model)
        stream?.cancel()
        stream = nil
        if !subscription.live && model.page == .monitor { return } // preserve the paused frame
        // Do not interpolate across a pause, page change or disconnected sampler.
        raw = nil
        history.removeAll(keepingCapacity: true)
        error = nil
        guard subscription.live else { return }
        let source = Bridge(language: subscription.language.rawValue)
        stream = source
        defer {
            source.cancel()
            if source === stream { stream = nil }
        }
        do {
            for try await value in try await source.stream(["monitor", String(subscription.interval)],
                                                as: MonitorSnapshot.self) {
                guard !Task.isCancelled, source === stream else { return }
                record(value, now: ProcessInfo.processInfo.systemUptime)
            }
            guard !Task.isCancelled, source === stream else { return }
            error = subscription.language("采样已中断，请刷新。", "Sampling stopped. Refresh to reconnect.")
        } catch {
            guard !Task.isCancelled, source === stream else { return }
            self.error = error.localizedDescription
        }
    }

    func record(_ value: MonitorSnapshot, now: TimeInterval) {
        raw = value
        if value.interfaces?[network] == nil && !network.isEmpty { network = "" }
        if value.disks?[drive] == nil && !drive.isEmpty { drive = "" }
        // A 60-second timer can fire milliseconds late. Keep its previous
        // endpoint so the longest interval can still draw a real segment.
        history.removeAll { now - $0.time > 60.25 }
        if history.count >= 121 { history.removeFirst() }
        history.append(HistoryPoint(value.selecting(network: network, drive: drive), now: now))
    }
}

extension Array where Element == HistoryPoint {
    func windowLabel(_ lang: Language) -> String {
        let duration = visibleSeconds
        if duration < 2 { return lang("实时", "Live") }
        return lang("最近 \(duration) 秒", "Last \(duration) seconds")
    }

    var visibleSeconds: Int {
        guard let first, let last else { return 60 }
        return Swift.min(60, Swift.max(1, Int((last.time - first.time).rounded())))
    }
}

struct Trend: View {
    @Environment(\.palette) private var colors
    let samples: [HistoryPoint]
    let metric: KeyPath<HistoryPoint, Double?>
    let color: Color
    var grid = false
    var percentage = true
    var maximum: Double?

    var body: some View {
        Canvas { context, size in
            guard size.width > 10, size.height > 10 else { return }
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
            if grid {
                var guides = Path()
                for index in 0...4 {
                    let y = bounds.minY + bounds.height * CGFloat(index) / 4
                    guides.move(to: CGPoint(x: 0, y: y))
                    guides.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(guides, with: .color(colors.divider),
                               style: StrokeStyle(lineWidth: 0.6))
            }
            guard let end = samples.last?.time else { return }
            let duration = max(0.001, end - (samples.first?.time ?? end))
            let values = samples.compactMap { $0[keyPath: metric] }.filter(\.isFinite)
            guard let peak = values.max() else { return }
            let ceiling = maximum ?? (percentage ? 100 : max(1, peak * 1.15))
            var segment = [CGPoint]()
            for sample in samples {
                if let value = sample[keyPath: metric], value.isFinite {
                    let x = bounds.maxX - bounds.width * min(1, max(0, end - sample.time) / duration)
                    let y = bounds.maxY - bounds.height * min(1, max(0, value / ceiling))
                    segment.append(CGPoint(x: x, y: y))
                } else {
                    // Do not draw a false zero or interpolate through missing samples.
                    draw(segment, bounds: bounds, context: &context, tip: false)
                    segment.removeAll(keepingCapacity: true)
                }
            }
            draw(segment, bounds: bounds, context: &context, tip: true)
        }
        .accessibilityHidden(true)
    }

    private func draw(_ points: [CGPoint], bounds: CGRect, context: inout GraphicsContext, tip: Bool) {
        guard let first = points.first, let last = points.last else { return }
        var line = Path()
        line.move(to: first)
        for point in points.dropFirst() { line.addLine(to: point) }
        var region = line
        region.addLine(to: CGPoint(x: last.x, y: bounds.maxY))
        region.addLine(to: CGPoint(x: first.x, y: bounds.maxY))
        region.closeSubpath()
        context.fill(region, with: .linearGradient(
            Gradient(colors: [color.opacity(0.23), color.opacity(0)]),
            startPoint: CGPoint(x: 0, y: points.map(\.y).min() ?? 0),
            endPoint: CGPoint(x: 0, y: bounds.maxY)))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: grid ? 1.5 : 1.3, lineCap: .round))
        if tip || points.count == 1 {
            let radius: CGFloat = grid ? 3.6 : 2.5
            context.fill(Path(ellipseIn: CGRect(x: last.x - radius, y: last.y - radius,
                                                width: radius * 2, height: radius * 2)), with: .color(color))
        }
    }
}
