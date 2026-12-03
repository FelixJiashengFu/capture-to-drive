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
                Button("粘贴截图", action: delegate.model.paste)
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = CaptureMenuBar(model: model) { [weak self] in self?.openMainWindow?() }
        polling = Task { await model.pollWhileRunning() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        polling?.cancel()
    }
}
