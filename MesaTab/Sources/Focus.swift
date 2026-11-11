import AppKit

enum Focus {
    /// Ativa o app escolhido trazendo a janela dele que está nesta mesa.
    static func activate(_ entry: SpaceApp) {
        let app = entry.app
        if app.isHidden { app.unhide() }

        guard let windowID = entry.windowIDs.first else {
            app.activate()
            return
        }

        if var psn = PrivateAPI.processSerialNumber(for: app.processIdentifier),
           PrivateAPI.bringToFront(&psn, windowID: windowID) {
            // ok
        } else {
            app.activate()
        }

        if let window = axWindow(pid: app.processIdentifier, windowID: windowID) {
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    private static func axWindow(pid: pid_t, windowID: CGWindowID) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows.first { PrivateAPI.windowID(of: $0) == windowID }
    }
}
