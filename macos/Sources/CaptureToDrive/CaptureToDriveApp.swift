import CoreServices
import SwiftUI

@main
@MainActor
struct CaptureToDriveApp: App {
    @NSApplicationDelegateAdaptor(CaptureAppDelegate.self) private var delegate

    var body: some Scene {
        Window("截图归档", id: "capture") {
            CaptureWindowContent(delegate: delegate)
        }
        .defaultSize(width: 980, height: 650)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .pasteboard) {
                Button("粘贴截图或文件", action: delegate.model.paste)
                    .keyboardShortcut("v", modifiers: .command)
            }
        }
    }
}

@MainActor
private struct CaptureWindowContent: View {
    let delegate: CaptureAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        CaptureView(model: delegate.model)
            .onAppear { delegate.openMainWindow = { [openWindow] in openWindow(id: "capture") } }
    }
}

@MainActor
final class CaptureAppDelegate: NSObject, NSApplicationDelegate {
    let model = CaptureModel()
    var openMainWindow: (() -> Void)?
    private var menuBar: CaptureMenuBar?
    private var polling: Task<Void, Never>?
    private var quitCompletelyRequested = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = CaptureMenuBar(
            model: model,
            openMainWindow: { [weak self] in self?.showMainWindow() },
            quitCompletely: { [weak self] in self?.quitCompletely() }
        )
        polling = Task { await model.pollWhileRunning() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitCompletelyRequested, !hasSystemQuitReason,
              sender.activationPolicy() == .regular, let menuBar,
              sender.setActivationPolicy(.accessory) else { return .terminateNow }

        menuBar.closePanel()
        for window in sender.windows where window.canBecomeMain {
            window.close()
        }
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard sender.activationPolicy() == .accessory else { return true }
        menuBar?.closePanel()
        showMainWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        polling?.cancel()
    }

    private var hasSystemQuitReason: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        // The system adds this parameter for logout, shutdown, restart, and Quit All.
        return event?.eventID == kAEQuitApplication && event?.paramDescriptor(forKeyword: kAEQuitReason) != nil
    }

    private func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        openMainWindow?()
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func quitCompletely() {
        quitCompletelyRequested = true
        NSApp.terminate(nil)
    }
}
