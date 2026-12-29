import Foundation
import Testing
@testable import MacTools

// Integration coverage for the actual NDJSON transport in a source checkout.
// These tests only list static categories or read the native sampler.
@Test @MainActor func bundledCatalogHasLocalizedCategories() async throws {
    let source = Bridge(language: "zh")
    defer { source.cancel() }
    let categories = try await source.request(["categories"], as: [CleanCategory].self)
    #expect(!categories.isEmpty)
    #expect(Set(categories.map(\.id)).count == categories.count)
    #expect(categories.allSatisfy { $0.size == nil })
    #expect(categories.contains { $0.id == "xcode-derived" && $0.group == "dev" })
    #expect(categories.contains { $0.id == "trash" && $0.extended == true })
    #expect(categories.contains { $0.id == "user-cache" && $0.extended == false })
    let english = Bridge(language: "en")
    defer { english.cancel() }
    let translated = try await english.request(["categories"], as: [CleanCategory].self)
    #expect(categories.map(\.id) == translated.map(\.id))
    #expect(categories.first?.name != translated.first?.name)
}

@Test @MainActor func invalidBridgeOperationCannotApply() async throws {
    let source = Bridge(language: "en")
    do {
        _ = try await source.request(["clean", "invalid-category"], as: ReviewedPlan.self)
        Issue.record("Unexpected review produced for an invalid category")
    } catch let error as BridgeError {
        #expect(error.message.contains("categories"))
    }
    source.cancel()
    do {
        _ = try await source.send(.apply, as: ActionResult.self)
        Issue.record("An expired session must never send an apply request")
    } catch is CancellationError {}
}

@Test @MainActor func monitorStreamsConsecutiveSamplesAndStops() async throws {
    let source = Bridge(language: "en")
    defer { source.cancel() }
    var stream = try await source.stream(["monitor", "0.5"], as: MonitorSnapshot.self).makeAsyncIterator()
    let first = try await stream.next()
    let second = try await stream.next()
    #expect(first != nil && first?.cpu == nil)
    #expect(first?.download == nil)
    #expect(second?.model.isEmpty == false)
    #expect(second?.processes.isEmpty == false)
    source.cancel()
    do {
        let after = try await stream.next()
        #expect(after == nil)
    } catch is CancellationError {}
}

@Test @MainActor func terminalRejectsArbitraryArguments() async {
    let source = Bridge(language: "en")
    defer { source.cancel() }
    for args in [["terminal", "update", "--yes"], ["ai status"]] {
        do {
            _ = try await source.request(args, as: ActionResult.self)
            Issue.record("Unexpected bridge operation")
        } catch { #expect(error is BridgeError) }
    }
}
