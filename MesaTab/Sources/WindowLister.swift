import AppKit

struct WindowInfo {
    let pid: pid_t
    let id: CGWindowID
    let bounds: CGRect
    let name: String?
}

/// Uma entrada do ⌘+Tab: uma janela (modo por janela) ou um app (modo por app).
struct SwitcherItem {
    let app: NSRunningApplication
    /// Janelas na mesa atual; a primeira é a que recebe o foco.
    let windowIDs: [CGWindowID]
    let title: String
    /// Tamanho da janela em pontos (zero no modo por app).
    let size: CGSize

    var windowID: CGWindowID? { windowIDs.first }
}

enum WindowLister {
    /// Janelas da mesa atual, da mais à frente para a mais atrás.
    ///
    /// "Estar na tela" não basta: durante (e logo depois) da troca de mesa as janelas das duas mesas
    /// estão na tela ao mesmo tempo. Por isso filtramos também pela mesa a que cada janela pertence.
    /// Sem Gravação de Tela, o macOS não informa os títulos aqui (eles vêm da Acessibilidade).
    static func windowsOnCurrentSpace(filterBySpace: Bool = true) -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let allowed: Set<CGWindowID>? = filterBySpace
            ? PrivateAPI.visibleSpaceIDs().flatMap { PrivateAPI.windowIDs(inSpaces: $0) }
            : nil

        return info.compactMap { window in
            if let allowed, let id = window[kCGWindowNumber as String] as? CGWindowID, !allowed.contains(id) { return nil }
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 60, bounds.height >= 40 else { return nil }
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha < 0.05 { return nil }
            return WindowInfo(pid: pid, id: id, bounds: bounds, name: window[kCGWindowName as String] as? String)
        }
    }

    /// Apps que têm pelo menos uma janela de verdade em outra mesa (não na atual).
    static func appsWithWindowsOnOtherSpaces() -> Set<pid_t> {
        guard let all = PrivateAPI.allSpaceIDs().flatMap({ PrivateAPI.windowIDs(inSpaces: $0) }),
              let current = PrivateAPI.visibleSpaceIDs().flatMap({ PrivateAPI.windowIDs(inSpaces: $0) }),
              let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let others = all.subtracting(current)
        var result = Set<pid_t>()
        for window in info {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, others.contains(id),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 60, bounds.height >= 40 else { continue }
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            result.insert(pid)
        }
        return result
    }

    static func items(separateWindows: Bool, mru: [pid_t]) -> [SwitcherItem] {
        let windows = windowsOnCurrentSpace()
        var apps: [pid_t: NSRunningApplication] = [:]
        for window in windows where apps[window.pid] == nil {
            if let app = NSRunningApplication(processIdentifier: window.pid),
               app.activationPolicy == .regular, !app.isTerminated {
                apps[window.pid] = app
            }
        }
        let valid = windows.filter { apps[$0.pid] != nil }
        return separateWindows
            ? windowItems(valid, apps: apps, frontmost: mru.first)
            : appItems(valid, apps: apps, mru: mru)
    }

    private static func windowItems(_ windows: [WindowInfo], apps: [pid_t: NSRunningApplication], frontmost: pid_t?) -> [SwitcherItem] {
        var axTitles: [pid_t: [CGWindowID: String]] = [:]
        var items: [SwitcherItem] = windows.compactMap { window in
            guard let app = apps[window.pid] else { return nil }
            var title = window.name ?? ""
            if title.isEmpty {
                if axTitles[window.pid] == nil { axTitles[window.pid] = AXHelper.titles(pid: window.pid) }
                title = axTitles[window.pid]?[window.id] ?? ""
            }
            if title.isEmpty { title = app.localizedName ?? "" }
            return SwitcherItem(app: app, windowIDs: [window.id], title: title, size: window.bounds.size)
        }
        // A janela em foco sempre primeiro, para ⌘+Tab ir direto à anterior.
        if let frontmost, let index = items.firstIndex(where: { $0.app.processIdentifier == frontmost }), index > 0 {
            items.insert(items.remove(at: index), at: 0)
        }
        return items
    }

    private static func appItems(_ windows: [WindowInfo], apps: [pid_t: NSRunningApplication], mru: [pid_t]) -> [SwitcherItem] {
        var order: [pid_t] = []
        var windowIDs: [pid_t: [CGWindowID]] = [:]
        for window in windows {
            if windowIDs[window.pid] == nil { order.append(window.pid) }
            windowIDs[window.pid, default: []].append(window.id)
        }
        var rank: [pid_t: Int] = [:]
        for (index, pid) in mru.enumerated() where rank[pid] == nil { rank[pid] = index }

        let sorted = order.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element] ?? Int.max
            let right = rank[rhs.element] ?? Int.max
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)

        return sorted.compactMap { pid in
            guard let app = apps[pid] else { return nil }
            return SwitcherItem(app: app, windowIDs: windowIDs[pid] ?? [], title: app.localizedName ?? "", size: .zero)
        }
    }
}
