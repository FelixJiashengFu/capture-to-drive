import AppKit
import SwiftUI

@MainActor
final class CaptureMenuBar: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()

    init(model: CaptureModel, openMainWindow: @escaping () -> Void, quitCompletely: @escaping () -> Void) {
        super.init()
        let button = statusItem.button
        button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "截图归档")
        button?.image?.isTemplate = true
        button?.toolTip = "截图归档"
        button?.setAccessibilityLabel("截图归档")
        button?.target = self
        button?.action = #selector(togglePanel)

        let view = MenuBarCaptureView(
            model: model,
            openMainWindow: { [weak self] in
                self?.closePanel()
                openMainWindow()
            },
            chooseImage: { [weak self] in self?.presentPicker(model.chooseImage) },
            chooseFolder: { [weak self] in self?.presentPicker(model.chooseFolder) },
            quitCompletely: quitCompletely
        )
        popover.contentViewController = NSHostingController(rootView: view)
        popover.behavior = .transient
    }

    @objc func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button, button.window != nil else { return }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePanel() {
        popover.close()
    }

    private func presentPicker(_ choose: () -> Void) {
        // Keep the preview panel open while the separate file picker is active.
        popover.behavior = .applicationDefined
        defer {
            popover.behavior = .transient
            popover.contentViewController?.view.window?.makeKey()
        }
        choose()
    }
}
