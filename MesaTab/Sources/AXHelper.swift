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
