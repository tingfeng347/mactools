import Foundation

// One newline-delimited response per request. Sizes are bytes; rates are bytes/s.
struct DeviceRates: Decodable, Sendable {
    let read, write: Double?
}

struct MonitorSnapshot: Decodable, Sendable {
    let model, brand: String
    let cpu, gpu: Double? // 0...100; unavailable during warm-up or without a driver
    let memoryUsed, memoryTotal, diskUsed, diskTotal, diskFree: Int64?
    var download, upload, diskRead, diskWrite: Double?
    var interface: String
    let processes: [RunningProcess]
    let errors: [String]
    var disk: String?
    var interfaces, disks: [String: DeviceRates]?

    func selecting(network: String, drive: String) -> Self {
        var result = self
        if !network.isEmpty, let io = interfaces?[network] {
            result.interface = network
            result.download = io.read
            result.upload = io.write
        }
        if !drive.isEmpty, let io = disks?[drive] {
            result.disk = drive
            result.diskRead = io.read
            result.diskWrite = io.write
        }
        return result
    }
}

struct RunningProcess: Decodable, Identifiable, Sendable, Hashable {
    let pid, ppid: Int
    let started: [Int] // seconds and microseconds
    let name, user: String
    let cpu: Double?
    let rss: Int64
    let threads: Int
    var id: String { "\(pid)-\(started)" }
}

struct InstalledApp: Decodable, Identifiable, Sendable, Hashable {
    let id, name, path, version, bundleID: String
    let size: Int64?
    let store: Bool
}

struct Residual: Decodable, Identifiable, Sendable, Hashable {
    let path, kind: String // cache, log, preferences, data, other
    let size: Int64
    let personal, selected: Bool
    var id: String { path }
}

struct UninstallPreview: Decodable, Sendable {
    let app: InstalledApp
    let source: String // Homebrew, App Store, Local
    let leftovers: [Residual]
    let requiresAdmin: Bool
    let output: String
    var skipped: [String]?
}

struct CleanCategory: Decodable, Identifiable, Sendable, Hashable {
    let id, name, group, detail: String
    let size: Int64?
    var extended: Bool?
    var scanState, scanError: String?

    func measurement(_ lang: Language) -> String {
        if let size { return Metric.size(size) }
        switch scanState {
        case "failed": return lang("扫描失败", "Scan failed")
        case "notInstalled": return lang("工具未安装", "Not installed")
        case "previewOnly": return lang("仅支持预览", "Preview only")
        case "absent": return lang("未找到缓存", "No cache")
        case nil: return lang("未扫描", "Not scanned")
        default: return lang("无法估算", "Unavailable")
        }
    }
}

struct ReviewedPlan: Decodable, Sendable {
    let output: String
    let size: Int64?
    let canApply: Bool
    var requiresTerminal: Bool?
    var packages: [SoftwareUpdate]?
    var note: String?
    var reviews: [String: String]?

    func disposition(_ id: String, _ lang: Language) -> String {
        switch reviews?[id] {
        case "skipped": lang("跳过", "Skipped")
        case "covered": lang("已包含在深度清理中", "Included in deep cleanup")
        case "reviewOnly": lang("仅检查", "Check only")
        case "command": lang("由 Homebrew 处理", "Handled by Homebrew")
        case "included": lang("将处理", "Included")
        default: ""
        }
    }

    func matches(_ items: [SoftwareUpdate]) -> Bool {
        guard !items.isEmpty, let packages, packages.count == items.count else { return false }
        return zip(items, packages).allSatisfy {
            $0.id == $1.id && $0.current == $1.current && $0.target == $1.target
                && $0.appTargets == $1.appTargets && $1.protectedApp != true
        }
    }
}

struct PackageOutcome: Decodable, Sendable, Identifiable {
    enum State: String, Decodable, Sendable {
        case verified, failed, unchanged, unverified, notRun

        func title(_ lang: Language) -> String {
            switch self {
            case .verified: lang("已核验", "Verified")
            case .failed: lang("失败", "Failed")
            case .unchanged: lang("未生效", "Not applied")
            case .unverified: lang("未能核验", "Unverified")
            case .notRun: lang("未执行", "Not run")
            }
        }
    }
    let id: String
    let state: State
    var actual: String?
}

struct ActionResult: Decodable, Sendable {
    let output: String
    let success: Bool
    var checks: [DiagnosticCheck]?
    var appManagement: Bool?
    var guidance: String?
    var outcomes: [PackageOutcome]?
}

struct DiagnosticCheck: Decodable, Sendable, Identifiable {
    let id, title, status, detail: String

    var needsAttention: Bool { status == "WARN" || status == "FAIL" }
}

struct PackageInfo: Decodable, Sendable {
    let name, source, title, version, description, homepage: String

    var website: URL? {
        guard let url = URL(string: homepage),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct SoftwareUpdate: Codable, Identifiable, Sendable, Hashable {
    let name, source, current: String
    var target: String
    var appPath: String?
    var appTargets: [String]?
    var protectedApp: Bool?
    var id: String { "\(source):\(name)" }
}

enum BridgeCommand: Sendable {
    case choose([String])
    case apply
}
