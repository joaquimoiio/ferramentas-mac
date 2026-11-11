import AppKit

enum Focus {
    /// Ativa o app escolhido trazendo a janela dele que está nesta mesa.
    static func activate(_ item: SwitcherItem) {
        let app = item.app
        if app.isHidden { app.unhide() }

        guard let windowID = item.windowID else {
            app.activate()
            return
        }

        if var psn = PrivateAPI.processSerialNumber(for: app.processIdentifier),
           PrivateAPI.bringToFront(&psn, windowID: windowID) {
            // ok
        } else {
            app.activate()
        }

        if let window = AXHelper.window(pid: app.processIdentifier, id: windowID) {
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }
}
