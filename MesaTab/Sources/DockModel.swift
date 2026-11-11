import AppKit

struct DockEntry {
    enum Kind { case desk, launcher, hidden, minimized, trash }
    enum Dot { case none, here, elsewhere }

    let kind: Kind
    let app: NSRunningApplication?
    /// Caminho do .app (nil se não deu para descobrir).
    let path: String?
    /// Janelas do app nesta mesa (da mais à frente para a mais atrás).
    let windowIDs: [CGWindowID]
    let name: String
    let icon: NSImage
    let badge: String?
    let dot: Dot
    let isPinned: Bool
    let minimizedCount: Int

    var signature: String {
        "\(kind)|\(path ?? "")|\(app?.processIdentifier ?? 0)|\(dot)|\(badge ?? "")|\(minimizedCount)|\(windowIDs.count)"
    }

    var tooltip: String {
        switch kind {
        case .hidden: return "\(name) (oculto)"
        case .minimized: return minimizedCount == 1 ? "\(name): 1 janela minimizada" : "\(name): \(minimizedCount) janelas minimizadas"
        case .launcher where app?.isHidden == true: return "\(name) (oculto)"
        case .launcher where minimizedCount > 0: return "\(name) (minimizado)"
        case .launcher where dot == .elsewhere: return "\(name) (aberto em outra mesa)"
        default: return name
        }
    }
}

/// Situação que vem do polling em segundo plano (badges e janelas minimizadas).
struct DockStatusSnapshot: Equatable {
    var badges: [String: String] = [:]
    var minimized: [pid_t: Int] = [:]
}

@MainActor
enum DockModel {
    static let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")

    /// A Lixeira tem algo? (se o macOS não deixar ler a pasta, considera vazia)
    static var trashIsFull: Bool {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: trashURL.path)) ?? []
        return items.contains { $0 != ".DS_Store" }
    }

    static func trashEntry() -> DockEntry {
        let full = trashIsFull
        let icon = NSImage(named: full ? NSImage.trashFullName : NSImage.trashEmptyName) ?? NSImage()
        return DockEntry(kind: .trash, app: nil, path: full ? "lixeira:cheia" : "lixeira:vazia", windowIDs: [],
                         name: "Lixeira", icon: icon, badge: nil, dot: .none, isPinned: false, minimizedCount: 0)
    }

    /// Quatro seções: apps desta mesa | apps fixos que não estão aqui | ocultos e minimizados | Lixeira.
    static func build(status: DockStatusSnapshot, icon: (String) -> NSImage) -> [[DockEntry]] {
        let windows = WindowLister.windowsOnCurrentSpace()
        var order: [pid_t] = []
        var windowIDs: [pid_t: [CGWindowID]] = [:]
        for window in windows {
            if windowIDs[window.pid] == nil { order.append(window.pid) }
            windowIDs[window.pid, default: []].append(window.id)
        }

        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        var byPID: [pid_t: NSRunningApplication] = [:]
        for app in running { byPID[app.processIdentifier] = app }

        // "Aberto em outra mesa" só se tiver janela lá (ou estiver oculto/minimizado);
        // app rodando sem nenhuma janela (ex.: depois de fechar a última) fica sem bolinha.
        let elsewhere = WindowLister.appsWithWindowsOnOtherSpaces()
        func isOpenElsewhere(_ app: NSRunningApplication) -> Bool {
            elsewhere.contains(app.processIdentifier) || app.isHidden || (status.minimized[app.processIdentifier] ?? 0) > 0
        }

        let pinnedPaths = Settings.dockPinned.map(NativeDock.normalize).filter { $0 != NativeDock.finderPath }
        let launcherPaths = [NativeDock.finderPath] + (Settings.dockShowPinned ? pinnedPaths : [])
        var pinnedIndex: [String: Int] = [NativeDock.finderPath: -1]
        for (index, path) in pinnedPaths.enumerated() where pinnedIndex[path] == nil { pinnedIndex[path] = index }

        func path(of app: NSRunningApplication) -> String? {
            app.bundleURL.map { NativeDock.normalize($0.path) }
        }
        func badge(for app: NSRunningApplication?, fallbackName: String) -> String? {
            status.badges[app?.localizedName ?? fallbackName] ?? status.badges[fallbackName]
        }

        // 1) Apps com janela nesta mesa: Finder e fixos na ordem do Dock, depois por ordem de abertura.
        let deskApps = order.compactMap { byPID[$0] }.sorted { lhs, rhs in
            let left = path(of: lhs).flatMap { pinnedIndex[$0] } ?? Int.max
            let right = path(of: rhs).flatMap { pinnedIndex[$0] } ?? Int.max
            if left != right { return left < right }
            return (lhs.launchDate ?? .distantPast) < (rhs.launchDate ?? .distantPast)
        }
        let deskPaths = Set(deskApps.compactMap(path(of:)))
        let deskPIDs = Set(deskApps.map(\.processIdentifier))
        let desk = deskApps.map { app -> DockEntry in
            let appPath = path(of: app)
            let name = app.localizedName ?? ""
            return DockEntry(kind: .desk, app: app, path: appPath, windowIDs: windowIDs[app.processIdentifier] ?? [],
                             name: name, icon: app.icon ?? appPath.map(icon) ?? NSImage(),
                             badge: badge(for: app, fallbackName: name), dot: .here,
                             isPinned: appPath.map { pinnedIndex[$0] != nil } ?? false, minimizedCount: 0)
        }

        // 2) Apps fixos que não têm janela nesta mesa (para abrir).
        let launchers = launcherPaths.filter { !deskPaths.contains($0) && FileManager.default.fileExists(atPath: $0) }.map { appPath -> DockEntry in
            let app = running.first { path(of: $0) == appPath }
            let name = app?.localizedName ?? FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
            return DockEntry(kind: .launcher, app: app, path: appPath, windowIDs: [], name: name, icon: icon(appPath),
                             badge: badge(for: app, fallbackName: name), dot: app.map(isOpenElsewhere) == true ? .elsewhere : .none,
                             isPinned: true, minimizedCount: app.flatMap { status.minimized[$0.processIdentifier] } ?? 0)
        }
        let launcherPIDs = Set(launchers.compactMap { $0.app?.processIdentifier })

        // 3) Apps não fixos que estão ocultos ou só com janelas minimizadas.
        let extra = running.compactMap { app -> DockEntry? in
            let pid = app.processIdentifier
            guard !deskPIDs.contains(pid), !launcherPIDs.contains(pid) else { return nil }
            let appPath = path(of: app)
            let name = app.localizedName ?? ""
            let appIcon = app.icon ?? appPath.map(icon) ?? NSImage()
            if app.isHidden {
                return DockEntry(kind: .hidden, app: app, path: appPath, windowIDs: [], name: name, icon: appIcon,
                                 badge: badge(for: app, fallbackName: name), dot: .elsewhere, isPinned: false, minimizedCount: 0)
            }
            if let count = status.minimized[pid], count > 0 {
                return DockEntry(kind: .minimized, app: app, path: appPath, windowIDs: [], name: name, icon: appIcon,
                                 badge: badge(for: app, fallbackName: name), dot: .elsewhere, isPinned: false, minimizedCount: count)
            }
            return nil
        }

        return [desk, launchers, extra, [trashEntry()]]
    }
}
