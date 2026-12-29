import Foundation

/// A waiting batch only owns the exact values the user clicked, never a process.
struct UpdateBatch: Identifiable, Sendable {
    let id = UUID()
    let items: [SoftwareUpdate]
    let action: PackageAction
    let language: Language
    var result: ActionResult?
    var executing: Bool { result == nil }
    var packageIDs: Set<String> { Set(items.map(\.id)) }
    var updateNames: String { items.map(\.name).joined(separator: ", ") }

    init(items: [SoftwareUpdate], action: PackageAction = .update, language: Language = .zh) {
        self.items = items
        self.action = action
        self.language = language
    }

    func updateTitle(_ lang: Language) -> String {
        let count = items.count
        if action == .install {
            if executing { return lang("正在安装 \(count) 项", "Installing \(count) item\(count == 1 ? "" : "s")") }
            return result?.success == true
                ? lang("\(count) 项安装已完成", "Installed \(count) item\(count == 1 ? "" : "s")")
                : lang("安装未完成", "Installation incomplete")
        }
        if executing {
            return lang("正在更新 \(count) 项", "Updating \(count) item\(count == 1 ? "" : "s")")
        }
        if result?.success == true {
            return lang("\(count) 项更新已完成", "\(count) update\(count == 1 ? "" : "s") completed")
        }
        return lang("更新未完成", "Update incomplete")
    }

    /// The bridge still validates a fresh inventory before both review and apply.
    /// An earlier upgrade may have changed a dependency while this job waited.
    func matches(_ plan: ReviewedPlan) -> Bool {
        action != .remove && plan.canApply && plan.requiresTerminal != true && plan.matches(items)
            && !plan.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @MainActor static func perform(_ batch: UpdateBatch, _ lang: Language) async throws -> ActionResult {
        guard batch.action != .remove else { throw CancellationError() }
        let bridge = Bridge(language: lang.rawValue)
        defer { bridge.cancel() }
        let plan = try await bridge.reviewPackages(batch.action, items: batch.items)
        guard batch.matches(plan) else {
            throw BridgeError(message: lang("软件列表已变化，请刷新后重试。", "Packages changed. Refresh and try again."))
        }
        return try await bridge.send(.apply, as: ActionResult.self)
    }
}

@MainActor @Observable
final class UpdateQueue {
    typealias Runner = @MainActor (UpdateBatch, Language) async throws -> ActionResult
    private let runner: Runner
    private(set) var current: UpdateBatch?
    private(set) var waiting: [UpdateBatch] = []
    private(set) var recent: [UpdateBatch] = []
    private(set) var completedIDs: Set<String> = []
    private(set) var revision = 0
    var notice: UUID?
    var showDetails = false

    init(run: @escaping Runner = UpdateBatch.perform) { runner = run }

    var runningUpdateIDs: Set<String> { current?.packageIDs ?? [] }

    var reservedIDs: Set<String> {
        waiting.reduce(into: runningUpdateIDs) { $0.formUnion($1.packageIDs) }
    }

    var waitingCount: Int { waiting.reduce(0) { $0 + $1.items.count } }

    @discardableResult
    func submit(_ items: [SoftwareUpdate], action: PackageAction = .update, language: Language) -> Bool {
        guard action == .update || action == .install else { return false }
        let batch = UpdateBatch(items: items, action: action, language: language)
        let ids = batch.packageIDs
        guard !ids.isEmpty, items.count == ids.count, ids.isDisjoint(with: reservedIDs),
              ids.isDisjoint(with: completedIDs) else { return false }
        if current != nil {
            waiting.append(batch)
        } else {
            notice = nil
            current = batch
            // A single consumer outlives all page tasks. No waiting jobs own
            // Homebrew locks, Python children, or timeouts.
            Task { await drain() }
        }
        return true
    }

    func cancelWaiting(_ id: UUID) {
        waiting.removeAll { $0.id == id }
    }

    private func drain() async {
        while var batch = current {
            do {
                batch.result = try await runner(batch, batch.language)
            } catch {
                let message = error.localizedDescription
                let hint = message.contains("App Store") ?
                    batch.language("已有 App Store 版本。请从 App Store 获取更新。",
                                   "An App Store copy is already installed. Check the App Store for updates.") : nil
                batch.result = ActionResult(output: message, success: false, guidance: hint)
            }
            if batch.result?.success == true { completedIDs.formUnion(batch.packageIDs) }
            recent.insert(batch, at: 0)
            recent = Array(recent.prefix(10))
            notice = showDetails ? nil : batch.id
            current = waiting.isEmpty ? nil : waiting.removeFirst()
        }
        completedIDs.removeAll()
        revision &+= 1
    }
}
