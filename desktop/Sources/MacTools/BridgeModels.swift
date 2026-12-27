import Foundation

// One newline-delimited response per request. Sizes are bytes; rates are bytes/s.
struct MonitorSnapshot: Decodable, Sendable {
    let model, brand: String
    let cpu, gpu: Double? // 0...100; unavailable during warm-up or without a driver
    let memoryUsed, memoryTotal, diskUsed, diskTotal, diskFree: Int64?
    let download, upload, diskRead, diskWrite: Double?
    let interface: String
    let processes: [RunningProcess]
    let errors: [String]
}

struct RunningProcess: Decodable, Identifiable, Sendable, Hashable {
    let pid, ppid: Int
    let started: [Int] // seconds and microseconds
    let name, user: String
    let cpu: Double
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
}

struct ActionResult: Decodable, Sendable {
    let output: String
    let success: Bool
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
