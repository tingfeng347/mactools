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
}

struct ReviewedPlan: Decodable, Sendable {
    let output: String
    let size: Int64?
    let canApply: Bool
    var requiresTerminal: Bool?
    var packages: [SoftwareUpdate]?
    var note: String?

    func matches(_ items: [SoftwareUpdate]) -> Bool {
        guard !items.isEmpty, let packages, packages.count == items.count else { return false }
        return zip(items, packages).allSatisfy {
            $0.id == $1.id && $0.current == $1.current && $0.target == $1.target
        }
    }
}

struct ActionResult: Decodable, Sendable {
    let output: String
    let success: Bool
    var checks: [DiagnosticCheck]?
    var appManagement: Bool?
    var guidance: String?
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
    let name, source, current, target: String
    var appPath: String?
    var id: String { "\(source):\(name)" }
}

enum BridgeCommand: Sendable {
    case choose([String])
    case apply
}
