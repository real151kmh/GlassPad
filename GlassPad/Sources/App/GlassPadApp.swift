import AppKit
import SwiftUI

@main
struct GlassPadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NSApp.sendAction(#selector(AppDelegate.openSettingsFromMenu(_:)), to: appDelegate, from: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
