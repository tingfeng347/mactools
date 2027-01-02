import SwiftUI

struct UpdateControl: View {
    let model: DesktopModel
    let job: UpdateBatch
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    private func batchRow(_ batch: UpdateBatch, _ status: String, cancellable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(status).font(.subheadline.bold())
                    .foregroundStyle(batch.result?.success == false ? colors.orange : colors.secondary)
                Spacer()
                if cancellable {
                    Button(lang("取消", "Cancel")) { model.queue.cancelWaiting(batch.id) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("update.cancel." + batch.id.uuidString)
                }
            }
            if let outcomes = batch.result?.outcomes, !outcomes.isEmpty {
                ForEach(outcomes) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: item.id + (item.actual.map { " · " + $0 } ?? ""))
                            .textSelection(.enabled)
                        Spacer()
                        Text(item.state.title(lang)).foregroundStyle(item.state == .verified ? colors.secondary : colors.orange)
                    }.font(.callout)
                }
            } else {
                Text(verbatim: batch.updateNames).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if !batch.retryItems.isEmpty {
                Button(lang("复核并重试失败项", "Recheck and retry failed items")) {
                    if model.queue.submit(batch.retryItems, action: batch.action, language: lang) {
                        model.queue.showDetails = false
                    }
                }
                .buttonStyle(.borderless)
                .disabled(model.applying || !Set(batch.retryItems.map(\.id)).isDisjoint(
                    with: model.queue.reservedIDs.union(model.queue.completedIDs)))
            }
            if let result = batch.result, !result.success {
                if result.appManagement == true,
                   let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
                    Link(lang("打开 App 管理设置", "Open App Management settings"), destination: settings)
                        .accessibilityIdentifier("update.appManagement")
                }
                let hint = result.guidance ?? lang("请刷新软件列表后再试。", "Refresh the software list and try again.")
                Text(verbatim: hint).font(.callout).foregroundStyle(colors.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !result.output.isEmpty, hint != result.output {
                    DisclosureGroup(lang("查看详情", "Show details")) {
                        Text(verbatim: result.output).font(.callout).foregroundStyle(colors.secondary)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    .accessibilityIdentifier("update.failureDetails")
                }
            }
            Rule()
        }
    }

    var body: some View {
        Button {
            model.queue.notice = nil
            model.queue.showDetails.toggle()
        } label: {
            HStack(spacing: 7) {
                if model.queue.unreadFailures > 0 {
                    Label(String(model.queue.unreadFailures), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.bold()).foregroundStyle(colors.orange)
                }
                if job.executing {
                    ProgressView().controlSize(.small)
                    Text(job.updateTitle(lang)).font(.callout)
                    if model.queue.waitingCount > 0 {
                        Text("+\(model.queue.waitingCount)").font(.caption.bold()).foregroundStyle(colors.action)
                    }
                } else {
                    Image(systemName: job.result?.success == true ? "checkmark.circle" : "exclamationmark.circle.fill")
                        .font(.system(size: 18)).foregroundStyle(job.result?.success == true ? colors.blue : colors.orange)
                }
            }
            .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(lang("查看安装与更新进度", "View installs and updates"))
        .accessibilityLabel(job.updateTitle(lang) + (model.queue.unreadFailures > 0 ?
            lang("，有 \(model.queue.unreadFailures) 批失败", ", \(model.queue.unreadFailures) failed batches") : ""))
        .accessibilityIdentifier("update.activity")
        .popover(isPresented: Binding(get: { model.queue.showDetails }, set: { model.queue.showDetails = $0 }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(lang("安装与更新", "Installs and updates")).font(.headline)
                    Spacer()
                    if model.queue.waitingCount > 0 {
                        Text(lang("\(model.queue.waitingCount) 项等待中", "\(model.queue.waitingCount) waiting"))
                            .font(.callout).foregroundStyle(colors.secondary)
                    }
                }
                if job.executing {
                    Text(lang("可以切换页面或最小化窗口。完成前请保持 MacTools 运行。",
                              "You can switch pages or minimize the window. Keep MacTools running until finished."))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let running = model.queue.current {
                            batchRow(running, running.updateTitle(lang))
                        }
                        ForEach(model.queue.waiting) { batch in
                            batchRow(batch, batch.action == .install ? lang("等待安装", "Waiting to install") :
                                     lang("等待更新", "Waiting to update"), cancellable: true)
                        }
                        ForEach(model.queue.recent) { batch in
                            batchRow(batch, batch.updateTitle(lang))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(310, max(job.result?.success == false ? 205 : 96,
                                             96 * CGFloat(model.queue.waiting.count + model.queue.recent.count + (model.updating ? 1 : 0)))))
                HStack {
                    Spacer()
                    Button(lang("关闭", "Close")) { model.queue.showDetails = false }
                        .accessibilityIdentifier("update.closeDetails")
                }
            }
            .padding(18).frame(width: 392)
        }
    }
}

struct NoticeSurface: View {
    @Environment(\.palette) private var colors
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        shape.fill(colors.notice)
            .overlay { shape.strokeBorder(colors.divider, lineWidth: 1 / scale) }
            .shadow(color: .black.opacity(colors.dark ? 0.22 : 0.08), radius: 8, y: 3)
    }
}

struct UpdateBanner: View {
    let model: DesktopModel
    let job: UpdateBatch
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let success = job.result?.success == true
        HStack(spacing: 12) {
            Button {
                model.queue.notice = nil
                model.queue.showDetails = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title2).foregroundStyle(success ? colors.blue : colors.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.updateTitle(lang)).font(.headline)
                        Text(success ? job.updateNames : job.result?.guidance ?? lang("点此查看失败原因", "View failure details"))
                            .font(.callout).foregroundStyle(colors.secondary).lineLimit(success ? 1 : 2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("update.notice")
            Button { model.queue.notice = nil } label: {
                Image(systemName: "xmark").font(.callout).frame(width: 22, height: 26)
            }
            .accessibilityLabel(lang("关闭通知", "Dismiss notification"))
            .accessibilityIdentifier("update.dismiss")
        }
        .buttonStyle(.plain)
        .padding(15).frame(width: 330)
        .background { NoticeSurface() }
        .task(id: phase) {
            guard phase == .active else { return }
            try? await Task.sleep(for: .seconds(success ? 6 : 12))
            if !Task.isCancelled && model.queue.notice == job.id { model.queue.notice = nil }
        }
    }
}
