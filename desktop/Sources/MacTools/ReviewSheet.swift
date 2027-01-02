import SwiftUI

/// The same process that produced the preview must own the confirmation.
/// Dismissing a preview consumes the session even if the operation failed.
@MainActor @Observable
final class ReviewSession: Identifiable {
    enum Kind {
        case uninstall
        case clean([CleanCategory])
        case remove([SoftwareUpdate])
    }

    let id = UUID()
    let kind: Kind
    let plan: ReviewedPlan
    private let owner: Bridge
    private(set) var executing = false
    private(set) var result: ActionResult?
    private var closed = false

    init(_ kind: Kind, plan: ReviewedPlan, owner: Bridge) {
        self.kind = kind
        self.plan = plan
        self.owner = owner
    }

    var canConfirm: Bool {
        switch kind {
        case .clean(let chosen):
            guard !chosen.isEmpty else { return false }
        case .remove(let items):
            guard plan.matches(items) else { return false }
        case .uninstall: break
        }
        return plan.canApply && plan.requiresTerminal != true
            && !plan.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !executing && !closed
    }

    func confirm(in model: DesktopModel) {
        guard canConfirm, !model.busy else { return }
        executing = true
        model.applying = true
        Task {
            defer {
                executing = false
                model.invalidateInventory()
                model.applying = false
                close()
            }
            do {
                result = try await owner.send(.apply, as: ActionResult.self)
            } catch {
                result = ActionResult(output: error.localizedDescription, success: false)
            }
        }
    }

    func close() {
        guard !executing, !closed else { return }
        owner.cancel()
        closed = true
    }
}

struct ReviewSheet: View {
    enum Outcome { case cancelled, attempted }

    @Environment(DesktopModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var expanded = false
    let session: ReviewSession
    let finished: (Outcome) -> Void

    private var cleaning: Bool {
        if case .clean = session.kind { return true }
        return false
    }

    private var title: String {
        if let result = session.result {
            if result.success { return cleaning ? lang("清理完成", "Cleanup complete") : lang("卸载完成", "Uninstall complete") }
            return cleaning ? lang("清理未完成", "Cleanup incomplete") : lang("卸载未完成", "Uninstall incomplete")
        }
        if session.executing { return cleaning ? lang("正在清理…", "Cleaning…") : lang("正在卸载…", "Uninstalling…") }
        if !session.canConfirm {
            return cleaning ? lang("没有可清理的内容", "Nothing to clean") : lang("无法卸载", "Can’t uninstall")
        }
        switch session.kind {
        case .clean(let rows):
            let count = rows.filter { ["included", "command"].contains(session.plan.reviews?[$0.id] ?? "included") }.count
            return lang("确认处理 \(count) 项？", "Process \(count) item\(count == 1 ? "" : "s")?")
        case .remove(let rows):
            return lang("卸载所选的 \(rows.count) 项软件？", "Uninstall \(rows.count) selected package\(rows.count == 1 ? "" : "s")?")
        case .uninstall: return lang("卸载应用", "Uninstall app")
        }
    }

    private var hint: String {
        if let result = session.result {
            return result.success ? lang("已处理你选择的项目。", "The selected items were processed.")
                : lang("部分内容可能已经更改。请刷新列表后再试。", "Some items may have changed. Refresh the list and try again.")
        }
        if session.plan.requiresTerminal == true {
            return lang("这个操作需要管理员帮助，未更改任何文件。",
                        "This action needs an administrator. No files were changed.")
        }
        if !session.canConfirm {
            return cleaning ? lang("未更改任何文件。可以返回选择其他项目。", "No files were changed. Try another category.")
                : lang("软件列表已变化，请刷新后重试。", "The software list changed. Refresh and try again.")
        }
        return cleaning
            ? lang("部分内容删除后无法恢复，请检查所选项目。", "Some files can’t be recovered. Check the selected items.")
            : lang("请先保存工作。依赖这些软件的应用可能无法使用。", "Save your work. Other apps may depend on this software.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.system(size: 19, weight: .semibold))
                Spacer()
                if session.canConfirm, let size = session.plan.size {
                    Text("≈ " + Metric.size(size)).monospacedDigit().foregroundStyle(colors.secondary)
                }
            }
            if session.executing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(lang("完成前请保持窗口打开。", "Keep this window open until it finishes."))
                }
            } else {
                Text(hint).foregroundStyle(colors.secondary).fixedSize(horizontal: false, vertical: true)
                if session.canConfirm || (cleaning && session.result == nil) { selection }
                let value = session.result?.output ?? session.plan.output
                if session.result?.success != true, !value.isEmpty {
                    DisclosureGroup(lang("查看详情", "Show details"), isExpanded: $expanded) {
                        OutputText(value: value).frame(height: 130)
                    }
                    .font(.callout).accessibilityIdentifier("review.details")
                }
                HStack {
                    Spacer()
                    Button(session.canConfirm ? lang("取消", "Cancel") : lang("完成", "Done"), role: .cancel) {
                        session.close()
                        dismiss()
                        finished(session.result == nil ? .cancelled : .attempted)
                    }
                    .accessibilityIdentifier("review.cancel")
                    .keyboardShortcut(.cancelAction)
                    if session.canConfirm {
                        Button(cleaning ? lang("确认清理", "Clean") : lang("确认卸载", "Uninstall"), role: .destructive) {
                            expanded = false
                            session.confirm(in: model)
                        }
                        .disabled(model.busy)
                        .buttonStyle(.borderedProminent).tint(Color(rgb: 0xC33B37))
                        .accessibilityIdentifier("review.apply")
                    }
                }
                .controlSize(.large)
            }
        }
        .padding(22).frame(width: 520)
        .interactiveDismissDisabled()
        .onDisappear { session.close() }
    }

    @ViewBuilder private var selection: some View {
        switch session.kind {
        case .clean(let rows):
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Rule() }
                        HStack(spacing: 12) {
                            Image(systemName: row.section.symbol).foregroundStyle(row.section.color(colors)).frame(width: 21)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(row.name).fontWeight(.medium).lineLimit(1)
                                    Spacer()
                                    Text(session.plan.disposition(row.id, lang)).font(.callout).foregroundStyle(colors.secondary)
                                }
                                Text(row.detail).font(.callout).foregroundStyle(colors.secondary).lineLimit(2)
                            }
                            Spacer()
                        }.frame(minHeight: 60)
                    }
                }.padding(.horizontal, 14)
            }
            .frame(height: min(195, CGFloat(rows.count) * 66))
            .background(colors.grouped, in: RoundedRectangle(cornerRadius: 10))
        case .remove(let rows):
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Rule() }
                        VStack(alignment: .leading, spacing: 4) {
                            PackageLabel(row: row, action: .remove, reviewing: true)
                            if let paths = row.appTargets, !paths.isEmpty {
                                Text(paths.count > 1 ? lang("将卸载整个套件", "Entire suite will be removed") :
                                    lang("应用", "Application")).font(.callout.bold())
                                ForEach(paths, id: \.self) { path in
                                    Text(verbatim: path).textSelection(.enabled).font(.callout)
                                }
                            }
                        }.padding(.vertical, 7).frame(minHeight: 56)
                    }
                }.padding(.horizontal, 14)
            }
            .frame(height: rows.contains(where: { !($0.appTargets ?? []).isEmpty }) ? 180 : min(180, CGFloat(rows.count) * 60))
            .background(colors.grouped, in: RoundedRectangle(cornerRadius: 10))
        case .uninstall: EmptyView() // Application removal is reviewed inline.
        }
    }
}

extension Metric {
    static func sum(_ sizes: [Int64?]) -> Int64? {
        var total: Int64 = 0
        for size in sizes {
            guard let size, size >= 0, Int64.max - size >= total else { return nil }
            total += size
        }
        return total
    }
}
