import SwiftUI

/// The same process that produced the preview must own the confirmation.
/// Dismissing a preview consumes the session even if the operation failed.
@MainActor @Observable
final class ReviewSession: Identifiable {
    enum Kind {
        case uninstall(name: String, personal: Bool)
        case clean(count: Int)
        case packages(PackageAction, Int)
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
        plan.canApply && plan.requiresTerminal != true
            && !plan.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !executing && !closed
    }

    var isUpdate: Bool {
        if case .packages(.update, _) = kind { return true }
        return false
    }

    func confirm(in model: DesktopModel) {
        guard canConfirm, !model.busy else { return }
        executing = true
        if isUpdate {
            model.updateNotice = nil
            model.showUpdateDetails = false
            model.lastUpdate = self
        } else {
            model.applying = true
        }
        // Finish a confirmed operation independently of view refreshes.
        Task {
            defer {
                executing = false
                if isUpdate {
                    model.updates = nil
                    model.updateRevision &+= 1
                    model.updateNotice = model.showUpdateDetails ? nil : id
                    UpdateNotifications.postIfNeeded(self, language: model.language)
                } else {
                    model.invalidateInventory()
                    model.applying = false
                }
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
    enum Outcome {
        case cancelled, attempted, terminal
    }

    @Environment(DesktopModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    let session: ReviewSession
    let finished: (Outcome) -> Void

    private var title: String {
        if let result = session.result {
            return result.success ? lang("操作完成", "Completed") : lang("操作未完成", "Operation failed")
        }
        switch session.kind {
        case .packages(let action, let count):
            if count == 1, action == .update, let package = session.plan.packages?.first {
                return lang("仅更新 ", "Update only ") + package.name
            }
            return action.verb(lang) + lang(" \(count) 个软件包", " \(count) package\(count == 1 ? "" : "s")")
        case .uninstall(let name, _): return lang("卸载 ", "Uninstall ") + name
        case .clean(let count): return lang("清理计划 · \(count) 项", "Cleanup plan · \(count) selected")
        }
    }

    private var warning: String {
        switch session.kind {
        case .packages(let action, _):
            action == .remove
                ? lang("请先保存工作。卸载后依赖这些软件的程序可能无法运行。", "Save your work. Other apps may rely on these packages.")
                : lang("请确认软件名称及来源。Homebrew 可能同时安装或更新必要的依赖。", "Check the names and sources. Homebrew may also install or update required dependencies.")
        case .uninstall(_, true):
            lang("请先保存工作，运行中的应用可能被强制退出。包含个人数据，请确认备份并核对路径。",
                 "Save your work first. The app may be forced to quit. Personal data included. Check your backup and paths.")
        case .uninstall:
            lang("请先保存工作，运行中的应用可能被强制退出。请核对下列路径。",
                 "Save your work first. The app may be forced to quit. Verify the paths below.")
        case .clean:
            lang("下列操作可能无法撤销。扫描大小仅供参考。", "Some actions cannot be undone. Scanned sizes are estimates.")
        }
    }

    private var previewHeight: CGFloat {
        guard case .packages = session.kind, let rows = session.plan.packages,
              session.result?.success != false, session.plan.note?.isEmpty != false else { return 276 }
        return min(276, max(72, CGFloat(rows.count) * 58 + 10))
    }

    private var destructive: Bool {
        if case .packages(let action, _) = session.kind { return action == .remove }
        return true
    }

    private var confirmTitle: String {
        switch session.kind {
        case .packages(.update, _): lang("后台更新", "Update in background")
        case .packages(let action, _): lang("确认", "") + action.verb(lang)
        case .uninstall: lang("确认卸载", "Uninstall")
        case .clean: lang("确认清理", "Clean")
        }
    }

    private func reopenInTerminal() {
        let command: String
        switch session.kind {
        case .packages: return
        case .uninstall: command = "remove"
        case .clean: command = "clean"
        }
        session.close()
        dismiss()
        finished(.terminal)
        model.terminal([command])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.title2.bold()).lineLimit(2).textSelection(.enabled)
            if session.result == nil {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colors.orange)
                    Text(warning).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if let size = session.plan.size {
                        Text("≈ " + Metric.size(size)).fontWeight(.semibold)
                    }
                }
            }
            Group {
                if case .packages(let action, _) = session.kind,
                   let rows = session.plan.packages, session.result?.success != false {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if let note = session.plan.note, !note.isEmpty {
                                Text(verbatim: note).foregroundStyle(colors.secondary)
                                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
                            }
                            ForEach(rows) { row in
                                PackageLabel(row: row, action: action, reviewing: true).frame(minHeight: 56)
                                Rule()
                            }
                        }
                        .padding(.horizontal, 15)
                    }
                } else {
                    OutputText(value: session.result?.output ?? session.plan.output)
                }
            }
            .frame(height: previewHeight)
            .background(colors.card, in: RoundedRectangle(cornerRadius: 12))
            .id(session.result != nil)
            if session.isUpdate && session.result == nil {
                UpdateNotificationPreference()
            }
            HStack {
                if session.executing {
                    ProgressView().controlSize(.small)
                    Text(lang("正在执行，请勿关闭窗口…", "Working. Please leave this window open."))
                } else {
                    if session.result == nil && !session.canConfirm {
                        Text(lang("此计划仅供预览", "Preview only")).foregroundStyle(colors.secondary)
                    }
                    Spacer()
                    Button(session.result == nil ? lang("取消", "Cancel") : lang("完成", "Done"), role: .cancel) {
                        session.close()
                        dismiss()
                        finished(session.result == nil ? .cancelled : .attempted)
                    }
                    .accessibilityIdentifier("review.cancel")
                    .keyboardShortcut(.cancelAction)
                    if session.result == nil, session.plan.requiresTerminal == true {
                        Button(lang("在终端重新选择", "Reselect in Terminal"), action: reopenInTerminal)
                            .accessibilityIdentifier("review.terminal")
                    } else if session.result == nil {
                        Button(confirmTitle, role: destructive ? .destructive : nil) {
                            session.confirm(in: model)
                            if session.isUpdate && session.executing { dismiss() }
                        }
                        .disabled(!session.canConfirm || model.busy)
                        .accessibilityIdentifier("review.apply")
                    }
                }
            }
            .controlSize(.large)
            .frame(height: 36)
        }
        .padding(24)
        .frame(width: 660)
        .interactiveDismissDisabled()
        .onDisappear { session.close() }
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
