import Foundation

/// A waiting batch only owns the exact values the user clicked, never a process.
struct UpdateBatch: Identifiable, Sendable {
    let id = UUID()
    var items: [SoftwareUpdate]
    let action: PackageAction
    let language: Language
    var result: ActionResult?
    var executing: Bool { result == nil }
    var packageIDs: Set<String> { Set(items.map(\.id)) }
    var retryItems: [SoftwareUpdate] {
        let failed = Set((result?.outcomes ?? []).filter {
            $0.state == .failed || $0.state == .unchanged
        }.map(\.id))
        return items.filter { failed.contains($0.id) }
    }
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

    @MainActor static func pin(_ items: [SoftwareUpdate], _ lang: Language) async throws -> [SoftwareUpdate] {
        let bridge = Bridge(language: lang.rawValue)
        defer { bridge.cancel() }
        return try await bridge.pinInstall(items)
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
    typealias Pin = @MainActor ([SoftwareUpdate], Language) async throws -> [SoftwareUpdate]
    private let pin: Pin?
    @ObservationIgnored private var checks: [UUID: Task<[SoftwareUpdate], Error>] = [:]
    private let runner: Runner
    private(set) var current: UpdateBatch?
    private(set) var waiting: [UpdateBatch] = []
    private(set) var recent: [UpdateBatch] = []
    private(set) var completedIDs: Set<String> = []
    private(set) var revision = 0
    var notice: UUID?
    private(set) var unreadFailures = 0
    var showDetails = false {
        didSet { if showDetails { unreadFailures = 0 } }
    }

    init() {
        runner = UpdateBatch.perform
        pin = UpdateBatch.pin
    }

    init(pin: Pin? = nil, run: @escaping Runner) {
        runner = run
        self.pin = pin
    }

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
        guard !items.contains(where: { $0.protectedApp == true }),
              !ids.isEmpty, items.count == ids.count, ids.isDisjoint(with: reservedIDs),
              ids.isDisjoint(with: completedIDs) else { return false }
        // Bind a direct click at submission time, even if another batch is
        // running. This lookup is read-only and does not own an apply session.
        if action == .install, let pin {
            checks[batch.id] = Task { try await pin(items, language) }
        }
        if current != nil {
            waiting.append(batch)
        } else {
            notice = nil
            current = batch
            // A single consumer owns all writes, independently of page tasks.
            Task { await drain() }
        }
        return true
    }

    func cancelWaiting(_ id: UUID) {
        guard waiting.contains(where: { $0.id == id }) else { return }
        checks.removeValue(forKey: id)?.cancel()
        waiting.removeAll { $0.id == id }
    }

    private func drain() async {
        while var batch = current {
            do {
                if let task = checks.removeValue(forKey: batch.id) {
                    let bound = try await task.value
                    guard bound.count == batch.items.count, zip(batch.items, bound).allSatisfy({
                        $0.id == $1.id && $0.current == $1.current && $1.protectedApp != true
                            && !$1.target.isEmpty && $1.target != "-" && ($0.target == "-" || $0.target == $1.target)
                    }) else {
                        throw BridgeError(message: batch.language("安装版本或来源有变化，请刷新。", "Version or source changed. Refresh the list."))
                    }
                    batch.items = bound
                    current = batch
                }
                batch.result = try await runner(batch, batch.language)
            } catch {
                let message = error.localizedDescription
                let hint = message.contains("App Store") ?
                    batch.language("已有 App Store 版本。请从 App Store 获取更新。",
                                   "An App Store copy is already installed. Check the App Store for updates.") :
                    (message.contains("→") ? message : nil)
                batch.result = ActionResult(output: message, success: false, guidance: hint,
                                            outcomes: batch.items.map { PackageOutcome(id: $0.id, state: .unverified) })
            }
            if batch.result?.success == true {
                completedIDs.formUnion(batch.packageIDs)
            } else {
                completedIDs.formUnion((batch.result?.outcomes ?? []).filter { $0.state == .verified }.map(\.id))
                if !showDetails { unreadFailures += 1 }
            }
            recent.insert(batch, at: 0)
            recent = Array(recent.prefix(10))
            notice = showDetails ? nil : batch.id
            current = waiting.isEmpty ? nil : waiting.removeFirst()
        }
        completedIDs.removeAll()
        revision &+= 1
    }
}
