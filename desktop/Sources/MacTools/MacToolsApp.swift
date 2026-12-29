import AppKit
import SwiftUI

@main
struct MacToolsApp: App {
    @NSApplicationDelegateAdaptor(DesktopDelegate.self) private var delegate
    private let model = DesktopModel()

    var body: some Scene {
        Window("MacTools", id: "desktop") {
            DesktopView(model: model)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1100, height: 734)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(model.language("设置…", "Settings…")) { model.navigate(to: .settings) }
                    .keyboardShortcut(",")
            }
        }
    }
}

@MainActor
private final class DesktopDelegate: NSObject, NSApplicationDelegate {
    weak var model: DesktopModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model?.busy == true {
            NSSound.beep()
            return .terminateCancel
        }
        model?.awake.stop()
        return .terminateNow
    }
}
