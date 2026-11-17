import Foundation

/// Preferências do MesaTab (alteradas pelo menu na barra).
enum Settings {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: [
            "separateWindows": true,
            "showPreviews": true,
            "maxPerRow": 4,
            "dockEnabled": true,
            "dockAutohide": NativeDock.originalAutohide,
            "dockShowPinned": true,
            "dockIconSize": NativeDock.suggestedIconSize,
            "rapooAltGr": true,
        ])
        // Na primeira vez, os apps fixos vêm do Dock do macOS.
        if defaults.array(forKey: "dockPinned") == nil {
            defaults.set(NativeDock.pinnedAppPaths(), forKey: "dockPinned")
        }
    }

    // MARK: - ⌘+Tab

    /// Uma entrada por janela (true) ou uma por app (false).
    static var separateWindows: Bool {
        get { defaults.bool(forKey: "separateWindows") }
        set { defaults.set(newValue, forKey: "separateWindows") }
    }

    /// Mostrar a prévia do conteúdo das janelas (precisa de Gravação de Tela).
    static var showPreviews: Bool {
        get { defaults.bool(forKey: "showPreviews") }
        set { defaults.set(newValue, forKey: "showPreviews") }
    }

    /// Máximo de cartões por linha no modo por janela (as linhas são equilibradas: 5 janelas = 3 + 2).
    static var maxPerRow: Int {
        get { min(max(defaults.integer(forKey: "maxPerRow"), 2), 8) }
        set { defaults.set(newValue, forKey: "maxPerRow") }
    }

    // MARK: - Dock da mesa

    static var dockEnabled: Bool {
        get { defaults.bool(forKey: "dockEnabled") }
        set { defaults.set(newValue, forKey: "dockEnabled") }
    }

    static var dockAutohide: Bool {
        get { defaults.bool(forKey: "dockAutohide") }
        set { defaults.set(newValue, forKey: "dockAutohide") }
    }

    static var dockShowPinned: Bool {
        get { defaults.bool(forKey: "dockShowPinned") }
        set { defaults.set(newValue, forKey: "dockShowPinned") }
    }

    static var dockIconSize: Int {
        get { min(max(defaults.integer(forKey: "dockIconSize"), 32), 80) }
        set { defaults.set(newValue, forKey: "dockIconSize") }
    }

    /// Caminhos dos apps fixos no Dock da mesa, em ordem.
    static var dockPinned: [String] {
        get { defaults.stringArray(forKey: "dockPinned") ?? [] }
        set { defaults.set(newValue, forKey: "dockPinned") }
    }

    // MARK: - Teclado

    /// Tecla ⌘ direita do teclado Rapoo funciona como AltGr (Option direito) enquanto o MesaTab está aberto.
    static var rapooAltGr: Bool {
        get { defaults.bool(forKey: "rapooAltGr") }
        set { defaults.set(newValue, forKey: "rapooAltGr") }
    }
}
