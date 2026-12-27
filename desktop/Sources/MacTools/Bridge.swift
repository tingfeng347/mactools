import AppKit
import Darwin
import Foundation
import os

struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// Each preview owns a child until confirmation or dismissal. The GUI never
// reconstructs an executable plan from paths, shell output or user defaults.
@MainActor
final class Bridge {
    private let language: String
    private var child: BridgeChild?
    private var pending = false
    private var generation = 0

    init(language: String) {
        self.language = language == "en" ? "en" : "zh"
    }

    func cancel() {
        generation &+= 1
        child?.cancel()
        child = nil
    }

    deinit { child?.cancel() }

    // Starting Python can block on executable lookup and process creation.
    // The owner may leave the page while the launch is still in flight.
    private func start(_ args: [String]) async throws -> BridgeChild {
        cancel()
        try Task.checkCancellation()
        let ticket = generation
        let session = try await Task.detached(priority: .userInitiated) { [language] in
            try BridgeChild(args, language: language)
        }.value
        guard ticket == generation, !Task.isCancelled else {
            session.cancel()
            throw CancellationError()
        }
        child = session
        return session
    }

    func request<T: Decodable & Sendable>(_ args: [String], as type: T.Type) async throws -> T {
        let session = try await start(args)
        return try await session.receive(as: type)
    }

    func reviewPackages(_ action: PackageAction, items: [SoftwareUpdate]) async throws -> ReviewedPlan {
        struct Selection: Encodable {
            let command = "packages"
            let items: [SoftwareUpdate]
        }
        var data = try JSONEncoder().encode(Selection(items: items))
        data.append(10)
        guard !items.isEmpty, data.count <= 1_048_576 else {
            throw BridgeError(message: language == "zh" ? "请缩小选择范围。" : "Choose fewer packages.")
        }
        let session = try await start(["packages", action.rawValue])
        return try await session.receive(as: ReviewedPlan.self, sending: data)
    }

    func send<T: Decodable & Sendable>(_ command: BridgeCommand, as type: T.Type) async throws -> T {
        guard let session = child, !pending else { throw CancellationError() }
        try Task.checkCancellation()
        pending = true
        defer { pending = false }
        let body: [String: Any]
        switch command {
        case .choose(let paths): body = ["command": "choose", "paths": paths]
        case .apply: body = ["command": "apply"]
        }
        var data = try JSONSerialization.data(withJSONObject: body)
        data.append(10)
        return try await session.receive(as: type, sending: data)
    }

    func stream<T: Decodable & Sendable>(_ args: [String], as type: T.Type) async throws -> AsyncThrowingStream<T, Error> {
        let session = try await start(args)
        return AsyncThrowingStream(unfolding: { try await session.receive(as: type) })
    }

    // All Terminal actions are fixed commands. Never interpret a package name,
    // file path or another string received from the child as a shell command.
    static func openTerminal(_ args: [String],
                             onFailure: @escaping @MainActor @Sendable (String) -> Void = { _ in }) throws {
        let commands = [["install"], ["update"], ["doctor"], ["remove"], ["clean"], ["optimize"],
                        ["mirror"], ["ai"], ["ai", "status"], ["top"], ["--help"]]
        guard commands.contains(args), !BridgeChild.testing else {
            throw BridgeError(message: "终端操作不可用 / Terminal action unavailable")
        }
        let cli = BridgeChild.resources.appendingPathComponent("bin/ma")
        guard FileManager.default.isExecutableFile(atPath: cli.path),
              let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else { throw BridgeError(message: "找不到 ma 或终端 / Cannot find ma or Terminal") }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacTools-\(UUID().uuidString).command")
        let escaped = cli.path.replacingOccurrences(of: "'", with: "'\\''")
        let script = "#!/bin/bash\n/bin/rm -f -- \"$0\"\nexec '\(escaped)' \(args.joined(separator: " "))\n"
        try Data(script.utf8).write(to: file, options: .withoutOverwriting)
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: .init()) { _, error in
                if let error {
                    try? FileManager.default.removeItem(at: file)
                    let message = error.localizedDescription
                    Task { @MainActor in onFailure(message) }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}

private struct Reply<Value: Decodable>: Decodable {
    let data: Value?
    let error: String?
}

private final class BridgeChild: Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    let process: Process
    let input: FileHandle
    let lines: AsyncThrowingStream<Data, Error>
    let continuation: AsyncThrowingStream<Data, Error>.Continuation
    let unavailable: BridgeError
    let timeoutError: BridgeError
    let readTimeout: Duration

    static var resources: URL {
        if Bundle.main.bundleURL.pathExtension == "app", let url = Bundle.main.resourceURL { return url }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static var testing: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["MACTOOLS_TEST_BRIDGE"] != nil
        #else
        return false
        #endif
    }

    init(_ args: [String], language: String) throws {
        let english = language == "en"
        timeoutError = BridgeError(message: english
            ? "MacTools timed out. Refresh to check the current state before retrying."
            : "操作超时，请刷新并核对当前状态后再试。")
        switch args.first {
        case "monitor": readTimeout = .seconds(75)
        case "uninstall": readTimeout = .seconds(300)
        case "doctor": readTimeout = .seconds(150)
        case "estimate", "clean": readTimeout = .seconds(max(90, 35 * args.count))
        default: readTimeout = .seconds(60)
        }
        unavailable = BridgeError(message: english
            ? "MacTools could not read the response. Check that Python 3.9+ is installed and retry."
            : "无法读取 MacTools 响应，请确认已安装 Python 3.9+ 后重试。")
        var script = Self.resources.appendingPathComponent("Bridge/mactools_desktop.py")
        if Bundle.main.bundleURL.pathExtension != "app" {
            script = Self.resources.appendingPathComponent("desktop/Bridge/mactools_desktop.py")
        }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MACTOOLS_TEST_BRIDGE"] {
            guard path.hasPrefix("/") else { throw unavailable }
            script = URL(fileURLWithPath: path)
        }
        #endif
        let files = FileManager.default
        let embedded = Self.resources.appendingPathComponent("python/bin/python3")
        let bundled = Bundle.main.bundleURL.pathExtension == "app" && files.isExecutableFile(atPath: embedded.path)
        let interpreters = bundled ? [embedded.path] : ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        guard files.isReadableFile(atPath: script.path),
              let python = interpreters
                .first(where: { files.isExecutableFile(atPath: $0) }) else { throw unavailable }

        let task = Process()
        let reader = Pipe(), writer = Pipe()
        task.executableURL = URL(fileURLWithPath: python)
        task.arguments = ["-I", "-B", "-u", script.path] + args
        var env = ProcessInfo.processInfo.environment.filter {
            ["HOME", "TMPDIR", "USER", "LOGNAME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"].contains($0.key)
        }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if bundled { env["PATH"] = embedded.deletingLastPathComponent().path + ":" + (env["PATH"] ?? "") }
        env["LANG"] = "en_US.UTF-8"
        env["MACTOOLS_LANG"] = language
        env["MACTOOLS_DESKTOP_APP"] = Bundle.main.bundleURL.path
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        task.environment = env
        task.currentDirectoryURL = URL(fileURLWithPath: "/")
        task.standardInput = writer
        task.standardOutput = reader
        task.standardError = FileHandle.nullDevice
        process = task
        input = writer.fileHandleForWriting
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (stream, sink) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingNewest(2))
        lines = stream
        continuation = sink
        try task.run()

        // Keep large inventories off the main actor. Bound both backlog and
        // line length so a hidden/minimized window cannot accumulate samples.
        let handle = reader.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [unavailable] in
            defer { sink.finish() }
            var buffer = Data()
            var block = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = Darwin.read(handle.fileDescriptor, &block, block.count)
                if count < 0, errno == EINTR { continue }
                if count <= 0 { break }
                var start = 0
                for i in 0..<count where block[i] == 10 {
                    buffer.append(contentsOf: block[start..<i])
                    if case .terminated = sink.yield(buffer) { return }
                    buffer = Data()
                    start = i + 1
                }
                buffer.append(contentsOf: block[start..<count])
                if buffer.count > 16 * 1024 * 1024 {
                    sink.finish(throwing: unavailable)
                    return
                }
            }
        }
    }

    func receive<T: Decodable & Sendable>(as type: T.Type, sending data: Data? = nil) async throws -> T {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
            // Only bound the worker's response, never the user's review time.
            let watchdog = Task {
                try await Task.sleep(for: data == nil ? readTimeout : .seconds(720))
                try Task.checkCancellation()
                continuation.finish(throwing: timeoutError)
                cancel()
            }
            defer { watchdog.cancel() }
            if let data {
                try await Task.detached { [input] in try input.write(contentsOf: data) }.value
            }
            var iterator = lines.makeAsyncIterator()
            let line = try await iterator.next()
            try Task.checkCancellation()
            guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
            guard let line else { throw unavailable }
            let response = try JSONDecoder().decode(Reply<T>.self, from: line)
            if let message = response.error { throw BridgeError(message: message) }
            guard let value = response.data else { throw unavailable }
            return value
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        let alreadyCancelled = cancelled.withLock { flag in
            defer { flag = true }
            return flag
        }
        guard !alreadyCancelled else { return }
        continuation.finish(throwing: CancellationError())
        // EOF gives a waiting confirmation (or a just-finished action) time to
        // close its temporary plan. Interrupt a busy scan only if still alive.
        try? input.close()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35) { [process] in
            if process.isRunning { process.terminate() }
        }
    }
}
