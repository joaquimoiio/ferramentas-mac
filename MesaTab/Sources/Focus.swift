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

        // O app já está na frente; achar a janela pela Acessibilidade leva ~20 ms,
        // então isso roda em segundo plano para não segurar o teclado e a tela.
        let pid = app.processIdentifier
        axQueue.async {
            if let window = AXHelper.window(pid: pid, id: windowID) {
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
        }
    }

    private static let axQueue = DispatchQueue(label: "MesaTab.Focus", qos: .userInteractive)
}
