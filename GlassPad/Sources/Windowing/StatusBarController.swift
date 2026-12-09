import AppKit
import Foundation

/// Manages the optional Menu Bar `NSStatusItem` with left-click toggle and right-click quick actions + Spaces submenu.
@MainActor
final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem?
    private let onToggleLauncher: @MainActor () -> Void
    private let onOpenSettings: @MainActor () -> Void
    private let onRefreshApps: @MainActor () -> Void
    private let onToggleMode: @MainActor () -> Void
    private let modeTitleProvider: @MainActor () -> String
    private let spacesProvider: @MainActor () -> [(id: UUID, name: String, isActive: Bool)]
    private let onSelectSpace: @MainActor (UUID) -> Void

    init(
        onToggleLauncher: @escaping @MainActor () -> Void,
        onOpenSettings: @escaping @MainActor () -> Void,
        onRefreshApps: @escaping @MainActor () -> Void,
        onToggleMode: @escaping @MainActor () -> Void,
        modeTitleProvider: @escaping @MainActor () -> String,
        spacesProvider: @escaping @MainActor () -> [(id: UUID, name: String, isActive: Bool)],
        onSelectSpace: @escaping @MainActor (UUID) -> Void
    ) {
        self.onToggleLauncher = onToggleLauncher
        self.onOpenSettings = onOpenSettings
        self.onRefreshApps = onRefreshApps
        self.onToggleMode = onToggleMode
        self.modeTitleProvider = modeTitleProvider
        self.spacesProvider = spacesProvider
        self.onSelectSpace = onSelectSpace
        super.init()
    }

    func setVisible(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let button = item.button {
                    let image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "GlassPad")
                    image?.isTemplate = true
                    button.image = image
                    button.toolTip = "GlassPad — Click to toggle launcher, Right-click for menu"
                    button.target = self
                    button.action = #selector(handleStatusClick(_:))
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                }
                statusItem = item
            }
        } else if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            onToggleLauncher()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu(from: sender)
        } else {
            onToggleLauncher()
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "Toggle GlassPad", action: #selector(menuToggleLauncher), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let modeItem = NSMenuItem(title: modeTitleProvider(), action: #selector(menuToggleMode), keyEquivalent: "")
        modeItem.target = self
        menu.addItem(modeItem)

        let spaces = spacesProvider()
        if !spaces.isEmpty {
            let spacesMenu = NSMenu()
            for space in spaces {
                let sItem = NSMenuItem(title: space.name, action: #selector(menuSelectSpace(_:)), keyEquivalent: "")
                sItem.target = self
                sItem.representedObject = space.id.uuidString
                sItem.state = space.isActive ? .on : .off
                spacesMenu.addItem(sItem)
            }
            let spacesParent = NSMenuItem(title: "Spaces", action: nil, keyEquivalent: "")
            spacesParent.submenu = spacesMenu
            menu.addItem(spacesParent)
        }

        menu.addItem(.separator())

        let rescanItem = NSMenuItem(title: "Rescan Applications", action: #selector(menuRefreshApps), keyEquivalent: "r")
        rescanItem.target = self
        menu.addItem(rescanItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit GlassPad", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuSelectSpace(_ sender: NSMenuItem) {
        if let rawID = sender.representedObject as? String, let uuid = UUID(uuidString: rawID) {
            onSelectSpace(uuid)
        }
    }

    @objc private func menuToggleLauncher() { onToggleLauncher() }
    @objc private func menuToggleMode() { onToggleMode() }
    @objc private func menuRefreshApps() { onRefreshApps() }
    @objc private func menuOpenSettings() { onOpenSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
