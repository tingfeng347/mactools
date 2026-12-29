import Foundation
import Testing
@testable import MacTools

private func item(_ name: String, _ source: String = "formula") -> SoftwareUpdate {
    SoftwareUpdate(name: name, source: source, current: "1", target: "2")
}

@Test @MainActor func failedUpdateDoesNotBlockLaterBatches() async {
    var calls: [String] = []
    var active = 0
    let queue = UpdateQueue { batch, _ in
        active += 1
        defer { active -= 1 }
        #expect(active == 1)
        calls.append(batch.updateNames)
        await Task.yield()
        if calls.count == 1 { throw BridgeError(message: "failure") }
        return ActionResult(output: "ok", success: true)
    }
    #expect(queue.submit([item("one")], language: .zh))
    #expect(queue.submit([item("two"), item("three")], language: .zh))
    #expect(queue.submit([item("four")], language: .zh))
    #expect(!queue.submit([item("two"), item("five")], language: .zh))
    #expect(!queue.submit([item("one")], language: .zh))
    #expect(!queue.submit([], language: .zh))
    #expect(queue.waitingCount == 3)
    #expect(queue.reservedIDs.count == 4)
    for _ in 0..<500 where queue.current != nil { await Task.yield() }
    #expect(calls == ["one", "two, three", "four"])
    #expect(queue.recent.map { $0.result?.success } == [true, true, false])
    #expect(queue.revision == 1 && queue.reservedIDs.isEmpty)
    #expect(queue.notice == queue.recent.first?.id)
}

@Test @MainActor func onlyWaitingUpdatesCanBeCancelled() async throws {
    let queue = UpdateQueue { _, _ in ActionResult(output: "done", success: true) }
    #expect(queue.submit([item("demo")], language: .zh))
    #expect(queue.submit([item("demo", "cask")], language: .zh))
    let running = try #require(queue.current)
    queue.cancelWaiting(running.id)
    #expect(queue.current?.id == running.id)
    let waiting = try #require(queue.waiting.first)
    queue.cancelWaiting(waiting.id)
    #expect(queue.waitingCount == 0 && queue.reservedIDs == ["formula:demo"])
    for _ in 0..<500 where queue.current != nil { await Task.yield() }
    #expect(queue.recent.map(\.id) == [running.id])
}

@Test func queuedPackageRequiresExactPlanAtExecution() {
    let a = item("test")
    let batch = UpdateBatch(items: [a])
    #expect(batch.matches(ReviewedPlan(output: "test", size: nil, canApply: true, packages: [a])))
    for rows in [[], [item("other")], [a, a], [item("test", "cask")],
                 [SoftwareUpdate(name: "test", source: "formula", current: "1", target: "3")]] {
        #expect(!batch.matches(ReviewedPlan(output: "test", size: nil, canApply: true, packages: rows)))
    }
    #expect(!batch.matches(ReviewedPlan(output: "test", size: nil, canApply: false, packages: [a])))
}

@Test func confirmedUpdatesOnlyClearTheirOwnSelection() {
    let one = item("one")
    let two = item("two")
    let three = item("three")
    var selection = PackageSelection(rows: [one, two, three])
    selection.toggle([one, two, three])
    selection.remove([one.id])
    #expect(selection.chosen == [two, three])
    let changed = SoftwareUpdate(name: three.name, source: three.source, current: "1", target: "3")
    selection = selection.refreshed(with: [two, changed])
    #expect(selection.chosen == [two])
}

@Test @MainActor func installsRunAlongsideQueuedUpdatesButRemovalRequiresConfirmation() async throws {
    var calls: [PackageAction] = []
    let queue = UpdateQueue { batch, _ in
        calls.append(batch.action)
        return ActionResult(output: "ok", success: true)
    }
    let app = SoftwareUpdate(name: "example", source: "cask", current: "-", target: "-")
    #expect(queue.submit([app], action: .install, language: .zh))
    #expect(!queue.submit([app], language: .zh))
    #expect(!queue.submit([item("other")], action: .remove, language: .zh))
    #expect(queue.submit([item("tool")], language: .zh))
    let installing = try #require(queue.current)
    #expect(installing.updateTitle(.zh).contains("安装"))
    #expect(installing.matches(ReviewedPlan(output: "example", size: nil, canApply: true, packages: [app])))
    #expect(!installing.matches(ReviewedPlan(output: "example", size: nil, canApply: true, requiresTerminal: true, packages: [app])))
    #expect(!installing.matches(ReviewedPlan(output: "example", size: nil, canApply: true, packages: [item("example", "cask")])))
    for _ in 0..<500 where queue.current != nil { await Task.yield() }
    #expect(calls == [.install, .update])
    #expect(queue.recent.last?.updateTitle(.zh).contains("安装") == true)
    #expect(queue.recent.first?.updateTitle(.zh).contains("更新") == true)
    #expect(queue.revision == 1 && queue.reservedIDs.isEmpty)
}
