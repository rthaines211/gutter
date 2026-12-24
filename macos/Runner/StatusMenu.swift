import AppKit

/// The menu bar item: server state and controls, there while the window is closed.
@MainActor
final class StatusMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let supervisor: ServerSupervisor
    private let openApp: () -> Void

    init(supervisor: ServerSupervisor, openApp: @escaping () -> Void) {
        self.supervisor = supervisor
        self.openApp = openApp
        super.init()
        supervisor.observe { [weak self] in self?.rebuild() }
        Updater.shared.observe { [weak self] in self?.rebuild() }
        rebuild()
    }

    /// Only when comics can't be served; series to review never warn.
    static func warns(_ problem: String?) -> Bool { problem != nil }

    /// Dimmed = the user stopped it. A server that failed to run warns instead.
    static func dims(_ state: ServerSupervisor.State, problem: String?) -> Bool {
        state == .stopped && !warns(problem)
    }

    /// Names the offline folders while the others are served. nil when stopped, and when
    /// waiting for a folder: the detail names it then.
    static func offlineLine(_ state: ServerSupervisor.State, folders: [[String: Any]]) -> String? {
        guard state != .stopped, state != .offline else { return nil }
        let paths = folders.filter { $0["online"] as? Bool == false }.compactMap { $0["path"] as? String }
        return paths.isEmpty ? nil : "Offline: \(paths.joined(separator: ", "))"
    }

    static func accessibilityLabel(_ problem: String?) -> String {
        switch problem {
        case nil: return "LCS: Local Comic Server"
        case "offline": return "LCS: a comics folder is offline"
        case "port": return "LCS: the port is in use by another app"
        case "crash": return "LCS: the server stopped unexpectedly"
        default: return "LCS: the server can't start"
        }
    }

    /// LCS's own mark (tools/make_lcs_icons.py), with a warning triangle beside it when
    /// asked. One template image, so the menu bar tints both.
    static func icon(warning: Bool) -> NSImage? {
        guard let mark = NSImage(named: "MenuBarIcon") else { return nil }
        mark.isTemplate = true
        guard warning else { return mark }
        let gap: CGFloat = 3, sign = NSSize(width: 13, height: 12)
        let size = NSSize(width: mark.size.width + gap + sign.width, height: mark.size.height)
        let both = NSImage(size: size, flipped: false) { _ in
            mark.draw(in: NSRect(origin: .zero, size: mark.size))
            warningSign(in: NSRect(origin: NSPoint(x: mark.size.width + gap, y: (size.height - sign.height) / 2),
                                   size: sign))
            return true
        }
        both.isTemplate = true
        return both
    }

    /// A filled triangle with the exclamation mark cut out. Drawn, not a system symbol:
    /// brand_name_guard_test keeps those out of the menu bar item.
    private static func warningSign(in r: NSRect) {
        let inset = r.insetBy(dx: 1, dy: 1) // the stroke rounds the corners outward
        let triangle = NSBezierPath()
        triangle.move(to: NSPoint(x: inset.midX, y: inset.maxY))
        triangle.line(to: NSPoint(x: inset.maxX, y: inset.minY))
        triangle.line(to: NSPoint(x: inset.minX, y: inset.minY))
        triangle.close()
        triangle.lineJoinStyle = .round
        triangle.lineWidth = 2
        NSColor.black.set()
        triangle.fill()
        triangle.stroke()
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(rect: NSRect(x: r.midX - 0.75, y: r.minY + 4, width: 1.5, height: 4)).fill()
        NSBezierPath(rect: NSRect(x: r.midX - 0.75, y: r.minY + 1.5, width: 1.5, height: 1.5)).fill()
    }

    private func rebuild() {
        let s = supervisor.status()
        let state = ServerSupervisor.State(rawValue: s["state"] as? String ?? "") ?? .stopped
        let detail = s["detail"] as? String ?? ""
        let urls = s["urls"] as? [String] ?? []
        let folders = s["folders"] as? [[String: Any]] ?? []
        let offline = Self.offlineLine(state, folders: folders)

        let problem = s["problem"] as? String
        item.button?.image = Self.icon(warning: Self.warns(problem))
        item.button?.setAccessibilityLabel(Self.accessibilityLabel(problem))
        item.button?.appearsDisabled = Self.dims(state, problem: problem)

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(label("LCS: \(state.rawValue.capitalized)"))
        if !detail.isEmpty { menu.addItem(label(detail)) }
        if let offline { menu.addItem(label(offline)) }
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
            start.isEnabled = !folders.isEmpty
            menu.addItem(start)
        } else {
            menu.addItem(action("Stop", #selector(stop)))
        }
        if state == .offline || offline != nil { menu.addItem(action("Retry", #selector(start))) }
        menu.addItem(.separator())
        menu.addItem(action("Open LCS", #selector(open)))
        menu.addItem(action("Add Folder…", #selector(addFolder)))
        menu.addItem(action("Show Logs", #selector(showLogs)))
        menu.addItem(action(Updater.menuTitle(available: Updater.shared.available), #selector(checkForUpdates)))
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
    @objc private func checkForUpdates() { Updater.shared.check() }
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
