import Foundation

/// Preferências do MesaTab (alteradas pelo menu na barra).
enum Settings {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: [
            "separateWindows": true,
            "showPreviews": true,
            "maxPerRow": 4,
        ])
    }

    /// Máximo de cartões por linha no modo por janela (as linhas são equilibradas: 5 janelas = 3 + 2).
    static var maxPerRow: Int {
        get { min(max(defaults.integer(forKey: "maxPerRow"), 2), 8) }
        set { defaults.set(newValue, forKey: "maxPerRow") }
    }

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
}
