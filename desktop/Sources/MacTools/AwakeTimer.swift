import Foundation

/// Owned by the app so navigation does not stop a download's sleep protection.
/// Only idle system sleep is inhibited. Display sleep and manual sleep still work.
@MainActor @Observable
final class AwakeTimer {
    private(set) var until: Date?
    private let begin: () -> () -> Void
    private var release: (() -> Void)?
    private var expiry: Task<Void, Never>?

    init(begin: @escaping () -> () -> Void = {
        let info = ProcessInfo.processInfo
        let activity = info.beginActivity(options: [.idleSystemSleepDisabled], reason: "MacTools Keep Awake")
        return { info.endActivity(activity) }
    }) {
        self.begin = begin
    }

    func start(seconds: Int) {
        guard (1...86400).contains(seconds) else { return }
        stop()
        release = begin()
        until = .now.addingTimeInterval(Double(seconds))
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        expiry?.cancel()
        expiry = nil
        release?()
        release = nil
        until = nil
    }
}
