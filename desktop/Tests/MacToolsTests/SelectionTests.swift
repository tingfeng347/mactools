import Foundation
import Testing
@testable import MacTools

private let testCategory = CleanCategory(id: "cache", name: "Cache", group: "app", detail: "Files", size: nil)

private func app(name: String = "Example", version: String = "1.0", bundle: String = "org.example.app",
                 store: Bool = false, size: Int64? = 123) -> InstalledApp {
    InstalledApp(id: "abc", name: name, path: "/Applications/Example.app", version: version,
                 bundleID: bundle, size: size, store: store)
}

@Test func installedAppIdentityDetectsSamePathReplacement() {
    let original = app()
    #expect(original.matchesIdentity(of: app(size: nil)))
    #expect(!original.matchesIdentity(of: app(store: true)))
    #expect(!original.matchesIdentity(of: app(version: "2.0")))
    #expect(!original.matchesIdentity(of: app(name: "Replacement")))
    #expect(!original.matchesIdentity(of: app(bundle: "org.example.new")))
    #expect(AppSort.size.precedes(original, app(size: nil)))
    #expect(AppSort.name.precedes(original, app(name: "Zoo")))
}

@Test func skippedItemsCannotBeProposedOrCountedEvenIfRepeatedInTheList() throws {
    let payload = """
    {"app":{"id":"1","name":"Demo","path":"/Demo.app","version":"1","bundleID":"org.demo","size":123,"store":false},
     "source":"Local","requiresAdmin":false,"output":"","skipped":["/link"],
     "leftovers":[{"path":"/link","kind":"cache","size":20,"selected":true,"personal":false}]}
    """
    let preview = try JSONDecoder().decode(UninstallPreview.self, from: Data(payload.utf8))
    var selection = ResidualSelection(preview)
    #expect(selection.items(.cache).isEmpty)
    selection.set(preview.leftovers, true)
    #expect(selection.paths.isEmpty)
    #expect(selection.chosen.isEmpty)
    #expect(selection.size == 123)
}

@Test func residualSelectionKeepsPersonalDataOptInAndSeparatePaths() {
    let a = Residual(path: "/example/cache/a", kind: "cache", size: 15, personal: false, selected: true)
    let b = Residual(path: "/example/cache/b", kind: "cache", size: 22, personal: false, selected: false)
    let c = Residual(path: "/example/personal", kind: "data", size: 11, personal: true, selected: true)
    let d = Residual(path: "/example/extra", kind: "unrecognized", size: 8, personal: false, selected: false)
    let preview = UninstallPreview(app: app(), source: "Local", leftovers: [a, b, c, d],
                                   requiresAdmin: false, output: "")
    var selection = ResidualSelection(preview)
    #expect(selection.items(.cache) == [a, b])
    #expect(selection.items(.other) == [d])
    #expect(selection.paths == Set([a.path]))
    #expect(selection.size == 138)
    selection.set(selection.items(.cache), true)
    #expect(selection.size == 160)
    selection.set([a], false)
    selection.set([c], true)
    #expect(selection.chosen == [b, c])
    #expect(selection.size == 156)
    selection.set([Residual(path: "/unknown", kind: "data", size: 999, personal: false, selected: true)], true)
    #expect(selection.chosen == [b, c])
}

@Test func cleanupFilteringAndEstimatesNeverOptIn() {
    let dev = CleanCategory(id: "xcode-derived", name: "Xcode 构建缓存", group: "dev", detail: "build files", size: nil)
    let app = CleanCategory(id: "app-cache", name: "Application", group: "app", detail: "cache", size: nil)
    let scanned = CleanCategory(id: app.id, name: app.name, group: app.group, detail: app.detail, size: 11)
    let unknown = CleanCategory(id: "other", name: "Other", group: "future", detail: "external", size: 90)
    var selection = CleanSelection([dev, app])
    #expect(selection.chosen.isEmpty)
    selection.set(dev, true)
    selection.update([scanned, unknown])
    #expect(selection.chosen == [dev])
    #expect(selection.scanned == Set([app.id]))
    #expect(unknown.section == .other)
    #expect(selection.matching(" xCoDe ", group: nil, onlySelected: false) == [dev])
    #expect(selection.matching(" files ", group: .dev, onlySelected: false) == [dev])
    #expect(selection.matching("", group: .app, onlySelected: true).isEmpty)
    #expect(selection.matching("", group: .app, onlySelected: false) == [scanned])
    selection.clear()
    #expect(selection.ids.isEmpty)
}

@Test @MainActor func expiredEmptyOrReadOnlyPlansNeverApply() {
    let model = DesktopModel(arguments: ["--language", "zh"])
    let source = Bridge(language: "zh")
    for plan in [ReviewedPlan(output: "Administrator required", size: nil, canApply: false),
                 ReviewedPlan(output: "\n ", size: nil, canApply: true)] {
        let blocked = ReviewSession(.clean([testCategory]), plan: plan, owner: source)
        blocked.confirm(in: model)
        #expect(!blocked.executing)
        #expect(!model.applying)
    }
    let plan = ReviewedPlan(output: "preview", size: 1, canApply: true)
    let closed = ReviewSession(.clean([testCategory]), plan: plan, owner: source)
    #expect(closed.canConfirm)
    closed.close()
    closed.confirm(in: model)
    #expect(!closed.executing)
    #expect(!closed.canConfirm)
}

@Test @MainActor func navigatingDuringConfirmedActionsIsBlockedAndInventoryCanExpire() {
    let model = DesktopModel(arguments: ["--page", "clean", "--language", "zh"])
    model.applying = true
    model.navigate(to: .settings)
    model.reload()
    #expect(model.page == .clean)
    #expect(model.refresh == 0)
    model.scannedSize = 20
    model.lastCheck = ActionResult(output: "ok", success: true)
    model.updates = []
    model.invalidateInventory()
    #expect(model.updates == nil)
    #expect(model.lastCheck == nil)
    #expect(model.scannedSize == nil)
}

@Test @MainActor func terminalAuthorizationAlwaysDisablesNativeConfirmation() {
    let plan = ReviewedPlan(output: "preview", size: nil, canApply: true, requiresTerminal: true)
    let review = ReviewSession(.clean([testCategory]), plan: plan, owner: Bridge(language: "en"))
    #expect(!review.canConfirm)
}

@Test func packageSelectionSeparatesSourcesAndTogglesFilteredResults() {
    let formula = SoftwareUpdate(name: "bat", source: "formula", current: "1", target: "2")
    let app = SoftwareUpdate(name: "bat", source: "cask", current: "3", target: "4")
    var selection = PackageSelection(rows: [formula, app])
    selection.toggle([formula])
    #expect(selection.chosen == [formula])
    selection.toggle([app])
    #expect(selection.chosen == [formula, app])
    selection.toggle([formula])
    #expect(selection.chosen == [app])
    selection.clear()
    #expect(selection.chosen.isEmpty)
    #expect(SoftwareUpdate(name: "visual-studio-code", source: "cask", current: "-", target: "-").searchKey == "visualstudiocode")
}

@Test @MainActor func confirmedUpdateCanLeaveThePageWithoutAllowingAnotherWrite() async {
    let model = DesktopModel(arguments: ["--page", "software", "--language", "zh"],
                             queue: UpdateQueue { _, _ in ActionResult(output: "ok", success: true) })
    let row = SoftwareUpdate(name: "example", source: "formula", current: "1", target: "2")
    #expect(model.queue.submit([row], language: .zh))
    #expect(model.updating && !model.applying && model.busy)
    model.navigate(to: .monitor)
    #expect(model.page == .monitor)
    let plan = ReviewedPlan(output: "Example", size: nil, canApply: true)
    let second = ReviewSession(.clean([testCategory]), plan: plan, owner: Bridge(language: "zh"))
    second.confirm(in: model)
    #expect(!second.executing)
    for _ in 0..<500 where model.updating { await Task.yield() }
    #expect(!model.busy)
    #expect(model.queue.notice == model.queue.recent.first?.id)
    #expect(model.lastUpdate?.result?.success == true)
    #expect(model.refresh == 0 && model.queue.revision == 1)
}

@Test func removalScopeUsesPlainLanguageAndReflectsSensitiveChoices() {
    let personal = Residual(path: "/private/personal", kind: "data", size: 11, personal: true, selected: false)
    let local = UninstallPreview(app: app(), source: "Local", leftovers: [personal],
                                 requiresAdmin: false, output: "preview /private/test\n brew uninstall")
    var selection = ResidualSelection(local)
    #expect(selection.removalSummary(.zh).contains("废纸篓"))
    #expect(selection.removalSummary(.zh).contains("保留"))
    #expect(!selection.removalSummary(.zh).contains("/private/"))
    selection.set([personal], true)
    #expect(selection.removalSummary(.zh).contains("个人数据"))
    #expect(selection.removalSummary(.en).contains("personal"))
    #expect(!selection.removalSummary(.zh).contains("保留"))
    let managed = UninstallPreview(app: app(), source: "Homebrew", leftovers: [],
                                   requiresAdmin: false, output: "brew uninstall")
    let description = ResidualSelection(managed).removalSummary(.zh)
    #expect(!description.contains("废纸篓"))
    #expect(!description.contains("brew uninstall"))
}

@Test @MainActor func destructiveActionsRequireACompleteSelection() {
    let source = Bridge(language: "zh")
    let item = SoftwareUpdate(name: "demo", source: "formula", current: "1", target: "-")
    let wrong = SoftwareUpdate(name: "demo", source: "cask", current: "1", target: "-")
    let plan = ReviewedPlan(output: "demo", size: nil, canApply: true, packages: [item])
    #expect(!ReviewSession(.clean([]), plan: plan, owner: source).canConfirm)
    #expect(!ReviewSession(.remove([]), plan: plan, owner: source).canConfirm)
    #expect(!ReviewSession(.remove([wrong]), plan: plan, owner: source).canConfirm)
    #expect(ReviewSession(.remove([item]), plan: plan, owner: source).canConfirm)
}

@Test func packageSearchUsesBothDisplayedAppAndCanonicalToken() {
    let row = SoftwareUpdate(name: "vendor/tap/short-token", source: "cask", current: "1", target: "2",
                             appPath: "/Applications/我的 Editor.app")
    #expect(row.searchKey.contains("我的editor"))
    #expect(row.searchKey.contains("vendor/tap/shorttoken"))
    var suite = row
    suite.appTargets = ["Editor.app", "Viewer.app"]
    #expect(!ReviewedPlan(output: "a", size: nil, canApply: true, packages: [suite]).matches([row]))
}

@Test func cleanupFailureCanBeExcludedWithoutDroppingZeroOrUnknownSizes() {
    let failed = CleanCategory(id: "a", name: "A", group: "dev", detail: "", size: nil, scanState: "failed")
    let zero = CleanCategory(id: "b", name: "B", group: "dev", detail: "", size: 0, scanState: "measured")
    let unknown = CleanCategory(id: "c", name: "C", group: "dev", detail: "", size: nil, scanState: "previewOnly")
    var selection = CleanSelection([failed, zero, unknown])
    for entry in selection.categories { selection.set(entry, true) }
    #expect(selection.failed == ["a"])
    selection.deselectFailed()
    #expect(selection.ids == ["b", "c"])
    #expect(zero.measurement(.zh) == "0 B")
    #expect(unknown.measurement(.zh) == "仅支持预览")
}
