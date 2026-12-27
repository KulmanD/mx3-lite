import AppKit
import SwiftUI

// The worker is a separate process, so the settings app has nothing to do
// without its window. Staying alive windowless left it unable to reopen:
// macOS only activated the existing process and no new window appeared.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct MX3LiteControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel(helperURL: HelperLocator.locate())

    var body: some Scene {
        WindowGroup("mx3-lite") {
            ContentView(model: model)
                .frame(minWidth: 680, minHeight: 560)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Refresh") { model.refresh(forceConfigReload: true) }
                    .keyboardShortcut("r")
            }
        }
    }
}
