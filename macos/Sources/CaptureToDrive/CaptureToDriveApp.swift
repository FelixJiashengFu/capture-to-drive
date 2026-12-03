import SwiftUI

@main
@MainActor
struct CaptureToDriveApp: App {
    @StateObject private var model = CaptureModel()

    var body: some Scene {
        Window("截图归档", id: "capture") {
            CaptureView(model: model)
                .task { await model.pollWhileOpen() }
        }
        .defaultSize(width: 980, height: 650)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .pasteboard) {
                Button("粘贴截图", action: model.paste)
                    .keyboardShortcut("v", modifiers: .command)
            }
        }
    }
}
