import AppKit

struct SpaceApp {
    let app: NSRunningApplication
    /// Janelas do app na mesa atual, da mais à frente para a mais atrás.
    let windowIDs: [CGWindowID]
}

enum WindowLister {
    /// Apps que têm janelas visíveis na mesa atual, do uso mais recente para o mais antigo.
    /// Não precisa de Gravação de Tela: lê só dono, camada e tamanho das janelas, nunca títulos ou conteúdo.
    static func appsOnCurrentSpace(mru: [pid_t]) -> [SpaceApp] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var order: [pid_t] = []
        var windows: [pid_t: [CGWindowID]] = [:]

        for window in info {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let windowID = window[kCGWindowNumber as String] as? CGWindowID else { continue }
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            if let bounds = window[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: bounds),
               rect.width < 60 || rect.height < 40 { continue }
            if windows[pid] == nil {
                order.append(pid)
                windows[pid] = []
            }
            windows[pid]?.append(windowID)
        }

        let apps: [SpaceApp] = order.compactMap { pid in
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular, !app.isTerminated else { return nil }
            return SpaceApp(app: app, windowIDs: windows[pid] ?? [])
        }

        var rank: [pid_t: Int] = [:]
        for (index, pid) in mru.enumerated() where rank[pid] == nil { rank[pid] = index }

        return apps.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.app.processIdentifier] ?? Int.max
            let right = rank[rhs.element.app.processIdentifier] ?? Int.max
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
    }
}
