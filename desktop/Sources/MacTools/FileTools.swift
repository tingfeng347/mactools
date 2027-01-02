import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum FileSearchMode: String, CaseIterable, Identifiable {
    case large, duplicates
    var id: String { rawValue }
    var symbol: String { self == .large ? "doc.text.magnifyingglass" : "doc.on.doc" }

    func title(_ lang: Language) -> String {
        self == .large ? lang("查找大文件", "Find large files") : lang("查找重复文件", "Find duplicates")
    }

    func hint(_ lang: Language) -> String {
        self == .large
            ? lang("按大小列出 100 MB 以上的文件，可调整范围。", "See files of 100 MB or more. Adjust the size anytime.")
            : lang("即使文件名不同，也能找出内容相同的副本。", "Spot identical copies, even with different names.")
    }
}

struct FileSearch: Identifiable {
    let id = UUID()
    let mode: FileSearchMode
    let folder: URL

    @MainActor static func choose(_ mode: FileSearchMode, lang: Language) async -> FileSearch? {
        guard let window = NSApp.keyWindow else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = false
        panel.message = mode.title(lang) + lang(" · 只查看，不删除任何文件", " · No files will be deleted")
        panel.prompt = lang("开始查找", "Search")
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return nil }
        if let path = realpath(url.path, nil) {
            defer { free(path) }
            return FileSearch(mode: mode, folder: URL(fileURLWithPath: String(cString: path), isDirectory: true))
        }
        return FileSearch(mode: mode, folder: url.resolvingSymlinksInPath())
    }
}

struct FileScanEvent: Decodable, Sendable {
    let phase: String
    let scanned, skipped, total: Int?
    let limited: Bool?
    let bytes: Int64?
    let groups: [FileSearchResult.Group]?
}

struct FileSearchResult: Codable, Sendable {
    struct Group: Codable, Sendable, Identifiable {
        let size: Int64
        let count: Int
        var paths: [String]
        var id: String { paths.first ?? "" }
    }

    let scanned, skipped, total: Int
    let limited: Bool
    let bytes: Int64
    let groups: [Group]

    func isValid(in folder: URL, mode: FileSearchMode) -> Bool {
        // Foundation can abbreviate /private/var to /var, while Python
        // emits realpath. Resolve the root once, never each returned path.
        var prefixes = [folder.standardizedFileURL.path + "/"]
        if let actual = realpath(folder.path, nil) {
            defer { free(actual) }
            prefixes.append(String(cString: actual) + "/")
        }
        return groups.allSatisfy { group in
            group.size > 0 && group.count >= group.paths.count &&
            (mode == .large ? group.count == 1 && group.paths.count == 1 : group.paths.count >= 2) &&
            group.paths.allSatisfy { path in
                prefixes.contains(where: { path.hasPrefix($0) }) && !path.split(separator: "/").contains("..")
            }
        }
    }
}

struct FileReportBuilder {
    private var groups: [FileSearchResult.Group] = []

    mutating func append(_ parts: [FileSearchResult.Group]) throws {
        for part in parts {
            guard part.count > 0, !part.paths.isEmpty, part.paths.count <= part.count else { throw CocoaError(.fileReadCorruptFile) }
            if let last = groups.indices.last, groups[last].paths.count < groups[last].count {
                guard groups[last].size == part.size, groups[last].count == part.count,
                      groups[last].paths.count + part.paths.count <= part.count else { throw CocoaError(.fileReadCorruptFile) }
                groups[last].paths.append(contentsOf: part.paths)
            } else {
                groups.append(part)
            }
        }
    }

    func finish(_ event: FileScanEvent, search: FileSearch) throws -> FileSearchResult {
        guard let scanned = event.scanned, let skipped = event.skipped, let total = event.total,
              let limited = event.limited, let bytes = event.bytes, total == groups.count,
              groups.allSatisfy({ $0.paths.count == $0.count }) else { throw CocoaError(.fileReadCorruptFile) }
        let result = FileSearchResult(scanned: scanned, skipped: skipped, total: total,
                                      limited: limited, bytes: bytes, groups: groups)
        guard result.isValid(in: search.folder, mode: search.mode) else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }
}

struct FileResultsView: View {
    let search: FileSearch
    let back, choose: () -> Void
    @Environment(\.language) private var lang
    @Environment(\.palette) private var colors
    @ViewState private var minimum = 100_000_000
    @ViewState private var retry = 0
    @ViewState private var result: FileSearchResult?
    @ViewState private var failure: String?
    @ViewState private var progress: String?
    @ViewState private var exportMessage: String?
    @ViewState private var page = 0
    @ViewState private var copyLimits: [String: Int] = [:]
    private let pageSize = 100
    @ViewState private var missing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button(action: back) {
                    Label(lang("返回工具", "Back to tools"), systemImage: "chevron.left")
                }
                .buttonStyle(.plain).foregroundStyle(colors.action)
                .accessibilityIdentifier("files.back")
                Rule(vertical: true).frame(height: 16)
                Label(search.folder.lastPathComponent, systemImage: "folder").lineLimit(1)
                    .truncationMode(.middle).help(search.folder.path)
                Spacer(minLength: 6)
                if search.mode == .large { sizeMenu }
                Button(lang("更换文件夹", "Change folder"), action: choose)
                    .buttonStyle(RowActionStyle())
                    .accessibilityIdentifier("files.choose")
            }
            .frame(height: 52)
            Rule()
            if let failure {
                Placeholder(title: lang("没能检查这个文件夹", "Couldn’t check this folder"),
                            symbol: "folder.badge.questionmark",
                            detail: lang("请确认文件夹可以打开，或选择一个更小的子文件夹。",
                                         "Make sure you can open it, or choose a smaller subfolder."),
                            retry: { retry += 1 })
                Text(verbatim: failure).textSelection(.enabled).font(.callout).lineLimit(5)
                    .foregroundStyle(colors.secondary).padding(.bottom)
            } else if let result {
                report(result)
            } else {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.regular)
                    Text(progress ?? lang("正在读取文件夹…", "Reading folder…")).monospacedDigit()
                    Text(lang("只检查选中的文件夹，不会更改文件。", "Only the selected folder is checked. Files stay untouched."))
                        .font(.callout).foregroundStyle(colors.secondary)
                    Button(lang("取消", "Cancel"), action: back).buttonStyle(RowActionStyle())
                        .accessibilityIdentifier("files.cancel")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 12)
        .task(id: [minimum, retry]) { await load() }
    }

    private var sizeMenu: some View {
        Menu {
            ForEach([1_000_000, 10_000_000, 100_000_000, 500_000_000, 1_000_000_000], id: \.self) { size in
                Button { minimum = size } label: {
                    let value = Metric.size(Int64(size))
                    if size == minimum { Label(value, systemImage: "checkmark") } else { Text(value) }
                }
            }
        } label: {
            Text(Metric.size(Int64(minimum)) + lang(" 以上", " or more"))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityIdentifier("files.minimum")
    }

    private func load() async {
        failure = nil
        progress = nil
        exportMessage = nil
        page = 0
        copyLimits = [:]
        result = nil
        missing = nil
        let bridge = Bridge(language: lang.rawValue)
        defer { bridge.cancel() }
        let threshold = search.mode == .large ? minimum : 1
        do {
            var builder = FileReportBuilder()
            let args = ["files-stream", search.mode.rawValue, search.folder.path, String(threshold)]
            for try await packet in try await bridge.stream(args, as: FileScanEvent.self) {
                try Task.checkCancellation()
                switch packet.phase {
                case "scan", "compare":
                    let count = packet.scanned ?? 0, skipped = packet.skipped ?? 0
                    let stage = packet.phase == "scan" ? lang("正在遍历", "Scanning") : lang("正在比较内容", "Comparing contents")
                    progress = stage + lang(" · 已检查 \(count) 个文件，跳过 \(skipped) 项",
                                            " · \(count) files checked, \(skipped) skipped")
                case "rows":
                    progress = lang("正在整理结果…", "Preparing results…")
                    try builder.append(packet.groups ?? [])
                case "done":
                    let report = try await Task.detached(priority: .userInitiated) { [builder, search] in
                        try builder.finish(packet, search: search)
                    }.value
                    try Task.checkCancellation()
                    result = report
                    return
                default: throw CocoaError(.fileReadCorruptFile)
                }
            }
            throw CocoaError(.fileReadCorruptFile)
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func exportReport(_ data: FileSearchResult) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "MacTools-\(search.mode.rawValue).json"
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await Task.detached {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                        try encoder.encode(data).write(to: url, options: .atomic)
                    }.value
                    exportMessage = lang("已导出全部结果", "All results exported")
                } catch { exportMessage = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private func report(_ data: FileSearchResult) -> some View {
        let duplicates = search.mode == .duplicates
        HStack {
            let amount = Metric.size(data.bytes)
            Text(duplicates ? lang("\(data.total) 组重复文件", "\(data.total) duplicate groups") :
                    lang("\(data.total) 个大文件", "\(data.total) large files"))
                .font(.system(size: 18, weight: .semibold))
            if data.total > 0 {
                Text(duplicates ? lang("副本合计 \(amount)", "Extra copies · \(amount)") : amount)
                    .foregroundStyle(colors.secondary)
            }
            Spacer()
            if !data.groups.isEmpty {
                Button(lang("导出清单…", "Export…")) { exportReport(data) }
                    .buttonStyle(.borderless).help(lang("导出所有页的完整路径和大小（JSON）", "Export full paths and sizes for all pages (JSON)"))
            }
            Button(lang("重新查找", "Search again")) { retry += 1 }
                .buttonStyle(.plain).foregroundStyle(colors.action)
                .accessibilityIdentifier("files.refresh")
        }
        .frame(height: 57)
        if let exportMessage {
            Text(exportMessage).font(.callout).foregroundStyle(colors.secondary).textSelection(.enabled)
        }
        if data.limited || data.skipped > 0 || data.groups.count < data.total {
            Text(notice(data)).font(.callout).foregroundStyle(colors.secondary).padding(.bottom, 10)
                .fixedSize(horizontal: false, vertical: true)
        }
        if data.groups.isEmpty {
            Placeholder(title: duplicates ? lang("没有找到重复文件", "No duplicates found") :
                            lang("没有找到这么大的文件", "No files of this size"),
                        symbol: "doc.text.magnifyingglass",
                        detail: lang("可以换个文件夹再查找。", "Try searching another folder."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(data.groups.dropFirst(page * pageSize).prefix(pageSize)) { group in
                        if duplicates {
                            HStack {
                                Text(lang("\(group.count) 个相同文件", "\(group.count) identical files")).fontWeight(.semibold)
                                Spacer()
                                Text(lang("每个 ", "Each ") + Metric.size(group.size))
                            }
                            .font(.callout).foregroundStyle(colors.secondary)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(colors.grouped, in: RoundedRectangle(cornerRadius: 8))
                            .padding(.vertical, 6)
                        }
                        let shown = copyLimits[group.id] ?? 20
                        ForEach(group.paths.prefix(shown), id: \.self) { path in
                            row(path, size: duplicates ? nil : group.size)
                        }
                        if group.paths.count > shown {
                            Button(lang("再显示 \(min(100, group.paths.count - shown)) 个副本", "Show more copies")) {
                                copyLimits[group.id] = shown + 100
                            }.buttonStyle(.borderless).padding(10)
                        }
                    }
                }
            }.id(page)
            if data.groups.count > pageSize {
                let pages = (data.groups.count + pageSize - 1) / pageSize
                HStack {
                    Button(lang("上一页", "Previous")) { page -= 1 }.disabled(page == 0)
                    Text("\(page + 1) / \(pages)").monospacedDigit()
                    Button(lang("下一页", "Next")) { page += 1 }.disabled(page + 1 >= pages)
                }.frame(maxWidth: .infinity).padding(.vertical, 6)
            }
        }
        Rule()
        Text(lang("已检查 \(data.scanned) 个文件 · 仅供查看，未更改任何文件",
                  "Checked \(data.scanned) files · No files were changed"))
            .font(.callout).foregroundStyle(colors.secondary).padding(.vertical, 10)
    }

    private func notice(_ data: FileSearchResult) -> String {
        var notes = [String]()
        if data.limited { notes.append(lang("文件夹过大，已显示部分结果。", "Partial scan. Choose a smaller folder.")) }
        if data.skipped > 0 { notes.append(lang("有 \(data.skipped) 项无法读取。", "\(data.skipped) items couldn’t be read.")) }
        if data.groups.count < data.total {
            notes.append(lang("按大小列出前 \(data.groups.count) 项。", "Showing the \(data.groups.count) largest results."))
        }
        return notes.joined(separator: " ")
    }

    private func row(_ path: String, size: Int64?) -> some View {
        let url = URL(fileURLWithPath: path, isDirectory: false)
        let parent = url.deletingLastPathComponent().path
        let relative = String(parent.dropFirst(search.folder.path.count))
        return HStack(spacing: 13) {
            Image(systemName: "doc").font(.system(size: 20)).foregroundStyle(colors.blue).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: url.lastPathComponent).fontWeight(.medium)
                Text(verbatim: missing == path ? lang("文件已移动，请重新查找", "File moved. Search again.") :
                        search.folder.lastPathComponent + relative)
                    .font(.callout).foregroundStyle(colors.secondary)
            }
            .lineLimit(1).truncationMode(.middle).help(path)
            Spacer()
            if let size { Text(Metric.size(size)).monospacedDigit().foregroundStyle(colors.secondary) }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.plain).help(lang("复制完整路径", "Copy full path"))
            .accessibilityLabel(lang("复制完整路径", "Copy full path"))
            Button {
                guard FileManager.default.fileExists(atPath: path) else { missing = path; return }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label(lang("在访达中显示", "Show in Finder"), systemImage: "magnifyingglass")
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(colors.action)
            .accessibilityIdentifier("files.reveal")
        }
        .frame(height: 59).padding(.horizontal, 10)
        .overlay(alignment: .bottom) { Rule().padding(.leading, 50) }
    }
}
