import AppKit

/// Avisa quando o Mission Control (3 dedos para cima) ou o Exposé do app (3 dedos para baixo) abre e fecha.
///
/// No macOS 26 as notificações de Acessibilidade do Dock ("AXExposeShowAllWindows"…) não chegam mais
/// (testado). O que é confiável: enquanto o Mission Control está aberto, o processo do Dock mostra
/// janelas de tela cheia na camada 18; fora dele, o Dock só tem a janela do papel de parede.
/// Conferir isso custa ~0,3 ms, então olhamos a cada 50 ms.
@MainActor
final class MissionControlObserver {
    var onChange: ((Bool) -> Void)?
    private(set) var isActive = false
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func check() {
        let active = Self.isMissionControlOnScreen()
        guard active != isActive else { return }
        isActive = active
        Diagnostics.log("mission control: \(active ? "abriu" : "fechou")")
        onChange?(active)
    }

    static func isMissionControlOnScreen() -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains { window in
            (window[kCGWindowOwnerName as String] as? String) == "Dock" && (window[kCGWindowLayer as String] as? Int) == 18
        }
    }
}
