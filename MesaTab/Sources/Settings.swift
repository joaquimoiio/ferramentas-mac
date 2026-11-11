import Foundation

/// Preferências do MesaTab (alteradas pelo menu na barra).
enum Settings {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: [
            "separateWindows": true,
            "showPreviews": true,
        ])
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
