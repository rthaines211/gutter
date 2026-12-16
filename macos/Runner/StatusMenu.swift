import AppKit

/// The menu bar item: server state and controls, there while the window is closed.
@MainActor
final class StatusMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let supervisor: ServerSupervisor
    private let openApp: () -> Void

    init(supervisor: ServerSupervisor, openApp: @escaping () -> Void) {
        self.supervisor = supervisor
        self.openApp = openApp
        super.init()
        supervisor.observe { [weak self] in self?.rebuild() }
        rebuild()
    }

    private func rebuild() {
        let s = supervisor.status()
        let state = ServerSupervisor.State(rawValue: s["state"] as? String ?? "") ?? .stopped
        let detail = s["detail"] as? String ?? ""
        let urls = s["urls"] as? [String] ?? []
        let hasFolders = !(s["folders"] as? [Any] ?? []).isEmpty

        // LCS's own mark (tools/make_lcs_icons.py), a template image so the
        // menu bar tints it; dimmed while the server is stopped.
        let image = NSImage(named: "MenuBarIcon")
        image?.isTemplate = true
        image?.accessibilityDescription = "LCS: Local Comic Server"
        item.button?.image = image
        item.button?.appearsDisabled = state == .stopped

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(label("LCS: \(state.rawValue.capitalized)"))
        if !detail.isEmpty { menu.addItem(label(detail)) }
        if state != .stopped, !urls.isEmpty {
            let copy = NSMenuItem(title: "Copy Server Address", action: nil, keyEquivalent: "")
            copy.submenu = NSMenu()
            for url in urls {
                let u = action(url, #selector(copyAddress(_:)))
                u.representedObject = url
                copy.submenu?.addItem(u)
            }
            menu.addItem(copy)
        }
        menu.addItem(.separator())
        if state == .stopped {
            let start = action("Start", #selector(start))
            start.isEnabled = hasFolders
            menu.addItem(start)
        } else {
            menu.addItem(action("Stop", #selector(stop)))
        }
        if state == .offline { menu.addItem(action("Retry", #selector(start))) }
        menu.addItem(.separator())
        menu.addItem(action("Open LCS", #selector(open)))
        menu.addItem(action("Add Folder…", #selector(addFolder)))
        menu.addItem(action("Show Logs", #selector(showLogs)))
        menu.addItem(.separator())
        menu.addItem(action("Quit LCS", #selector(quit), key: "q"))
        item.menu = menu
    }

    private func label(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func action(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func copyAddress(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    // Start and Retry: restart() also clears the failure count.
    @objc private func start() { supervisor.restart() }
    @objc private func stop() { supervisor.stop() }
    @objc private func open() { openApp() }
    @objc private func showLogs() { NSWorkspace.shared.open(supervisor.logURL) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func addFolder() {
        NSApp.activate(ignoringOtherApps: true) // else the panel opens behind other apps
        ServerChannel.chooseFolders { [weak self] urls in
            guard let self else { return }
            do {
                for url in urls { try self.supervisor.addFolder(url) }
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}
