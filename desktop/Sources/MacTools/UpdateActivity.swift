import SwiftUI
import UserNotifications

extension ReviewSession {
    func updateTitle(_ lang: Language) -> String {
        guard case .packages(.update, let count) = kind else { return "" }
        if executing {
            return lang("正在更新 \(count) 项", "Updating \(count) item\(count == 1 ? "" : "s")")
        }
        if result?.success == true {
            return lang("\(count) 项更新已完成", "\(count) update\(count == 1 ? "" : "s") completed")
        }
        return lang("更新未完成", "Update incomplete")
    }

    var updateNames: String {
        plan.packages?.map(\.name).joined(separator: ", ") ?? plan.output
    }
}

@MainActor
enum UpdateNotifications {
    static let key = "backgroundUpdateNotifications"

    static func postIfNeeded(_ job: ReviewSession, language: Language) {
        guard UserDefaults.standard.bool(forKey: key), Bundle.main.bundleURL.pathExtension == "app",
              !NSApp.isActive || NSApp.keyWindow == nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "MacTools"
        content.body = job.updateTitle(language)
        let request = UNNotificationRequest(identifier: job.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

struct UpdateNotificationPreference: View {
    @Environment(\.language) private var lang
    @AppStorage(UpdateNotifications.key) private var enabled = false
    @ViewState private var denied = false
    @ViewState private var requesting = false

    var body: some View {
        Toggle(lang("切到其他应用时通过系统通知提醒我", "Notify me when MacTools is in the background"),
               isOn: Binding(get: { enabled }, set: { value in
            if !value { enabled = false; return }
            guard Bundle.main.bundleURL.pathExtension == "app" else { return }
            requesting = true
            Task {
                let center = UNUserNotificationCenter.current()
                enabled = (try? await center.requestAuthorization(options: [.alert])) == true
                denied = !enabled
                requesting = false
            }
        }))
        .font(.callout)
        .disabled(requesting)
        .accessibilityIdentifier("update.notifications")
        .alert(lang("系统通知未开启", "System notifications are off"), isPresented: $denied) {
            Button(lang("知道了", "OK")) {}
        } message: {
            Text(lang("可在系统设置的通知中允许 MacTools 发送通知。窗口内仍会显示更新结果。",
                      "Allow MacTools in System Settings → Notifications. The result will still appear in the app."))
        }
    }
}

struct UpdateControl: View {
    @Bindable var model: DesktopModel
    let job: ReviewSession
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors

    var body: some View {
        Button {
            model.updateNotice = nil
            model.showUpdateDetails.toggle()
        } label: {
            HStack(spacing: 7) {
                if job.executing {
                    ProgressView().controlSize(.small)
                    Text(job.updateTitle(lang)).font(.callout)
                } else {
                    Image(systemName: job.result?.success == true ? "checkmark.circle" : "exclamationmark.circle.fill")
                        .font(.system(size: 18)).foregroundStyle(job.result?.success == true ? colors.blue : colors.orange)
                }
            }
            .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(lang("查看更新详情", "View update details"))
        .accessibilityLabel(job.updateTitle(lang))
        .accessibilityIdentifier("update.activity")
        .popover(isPresented: $model.showUpdateDetails, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(job.updateTitle(lang)).font(.headline)
                if job.executing {
                    Text(lang("可以切换页面或最小化窗口，更新完成前请保持 MacTools 运行。",
                              "You can navigate or minimize the window. Keep MacTools running until the update finishes."))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let result = job.result, !result.success {
                    OutputText(value: result.output).frame(height: 180)
                } else {
                    ScrollView {
                        Text(verbatim: job.plan.output).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(220, CGFloat(max(2, job.plan.output.components(separatedBy: "\n").count)) * 28))
                }
                HStack {
                    Spacer()
                    Button(lang("关闭", "Close")) { model.showUpdateDetails = false }
                        .accessibilityIdentifier("update.closeDetails")
                }
            }
            .padding(18).frame(width: 370)
        }
    }
}

struct UpdateBanner: View {
    let model: DesktopModel
    let job: ReviewSession
    @Environment(\.palette) private var colors
    @Environment(\.language) private var lang
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let success = job.result?.success == true
        HStack(spacing: 12) {
            Button {
                model.updateNotice = nil
                model.showUpdateDetails = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title2).foregroundStyle(success ? colors.blue : colors.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.updateTitle(lang)).font(.headline)
                        Text(success ? job.updateNames : lang("点此查看失败原因", "View failure details"))
                            .font(.callout).foregroundStyle(colors.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("update.notice")
            Button { model.updateNotice = nil } label: {
                Image(systemName: "xmark").font(.callout).frame(width: 22, height: 26)
            }
            .accessibilityLabel(lang("关闭通知", "Dismiss notification"))
            .accessibilityIdentifier("update.dismiss")
        }
        .buttonStyle(.plain)
        .padding(15).frame(width: 330)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(colors.divider) }
        .shadow(color: .black.opacity(0.13), radius: 10, y: 4)
        .task(id: phase) {
            guard phase == .active else { return }
            try? await Task.sleep(for: .seconds(success ? 6 : 12))
            if !Task.isCancelled && model.updateNotice == job.id { model.updateNotice = nil }
        }
    }
}
