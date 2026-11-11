import AppKit

/// Acesso às janelas pela Acessibilidade (títulos e foco), sem precisar de Gravação de Tela.
enum AXHelper {
    static func configureTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
    }

    static func windows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return [] }
        return windows
    }

    static func window(pid: pid_t, id: CGWindowID) -> AXUIElement? {
        windows(pid: pid).first { PrivateAPI.windowID(of: $0) == id }
    }

    static func isMinimized(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    static func minimizedCount(pid: pid_t) -> Int {
        windows(pid: pid).filter(isMinimized).count
    }

    /// Tira uma janela do app da minimização e foca nela.
    static func restoreMinimized(_ app: NSRunningApplication) -> Bool {
        guard let window = windows(pid: app.processIdentifier).first(where: isMinimized) else { return false }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        if let id = PrivateAPI.windowID(of: window) {
            Focus.activate(SwitcherItem(app: app, windowIDs: [id], title: "", size: .zero))
        }
        return true
    }

    /// Badges de notificação (ex.: "3" no Slack) lidos do Dock do macOS, pelo nome do app.
    static func dockBadges(dockPID: pid_t) -> [String: String] {
        let dock = AXUIElementCreateApplication(dockPID)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dock, kAXChildrenAttribute as CFString, &children) == .success,
              let lists = children as? [AXUIElement] else { return [:] }
        var result: [String: String] = [:]
        for list in lists {
            var items: CFTypeRef?
            guard AXUIElementCopyAttributeValue(list, kAXChildrenAttribute as CFString, &items) == .success,
                  let tiles = items as? [AXUIElement] else { continue }
            for tile in tiles {
                var title: CFTypeRef?
                var label: CFTypeRef?
                guard AXUIElementCopyAttributeValue(tile, kAXTitleAttribute as CFString, &title) == .success,
                      let name = title as? String,
                      AXUIElementCopyAttributeValue(tile, "AXStatusLabel" as CFString, &label) == .success,
                      let badge = label as? String, !badge.isEmpty else { continue }
                result[name] = badge
            }
        }
        return result
    }

    /// Títulos das janelas do app, por ID de janela.
    static func titles(pid: pid_t) -> [CGWindowID: String] {
        var result: [CGWindowID: String] = [:]
        for window in windows(pid: pid) {
            guard let id = PrivateAPI.windowID(of: window) else { continue }
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success,
               let title = value as? String {
                result[id] = title
            }
        }
        return result
    }
}
