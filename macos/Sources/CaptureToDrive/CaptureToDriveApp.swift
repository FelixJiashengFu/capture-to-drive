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
                Button("粘贴截图或文件") {
                    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
                        editor.paste(nil)
                    } else {
                        delegate.model.paste()
                    }
                }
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
        if hasSystemQuitReason { return .terminateNow }
        if !quitCompletelyRequested, sender.activationPolicy() == .regular, let menuBar,
           sender.setActivationPolicy(.accessory) {
            menuBar.closePanel()
            for window in sender.windows where window.canBecomeMain { window.close() }
            return .terminateCancel
        }
        guard model.waitingInMemory > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "还有 \(model.waitingInMemory) 项未完成，确定退出？"
        alert.informativeText = "完全退出会丢弃内存中的待传内容，重新打开也无法恢复。已完成的上传和本地副本不受影响。"
        alert.addButton(withTitle: "继续运行")
        alert.addButton(withTitle: "仍然退出")
        if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
        quitCompletelyRequested = false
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
