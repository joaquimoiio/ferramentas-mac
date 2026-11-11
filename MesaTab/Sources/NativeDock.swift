import AppKit

/// Esconde/restaura o Dock do macOS e lê a configuração dele.
/// Esconder = "ocultar automaticamente" com atraso enorme, então ele nunca aparece.
/// Os valores originais ficam guardados para voltar exatamente como estavam.
enum NativeDock {
    private static let savedKey = "nativeDockSaved"
    private static let hiddenDelay = 1000.0
    static let finderPath = "/System/Library/CoreServices/Finder.app"

    private static var dockDefaults: UserDefaults? { UserDefaults(suiteName: "com.apple.dock") }

    static var isHiddenByUs: Bool { UserDefaults.standard.dictionary(forKey: savedKey) != nil }

    /// "Ocultar automaticamente" original do Dock do macOS (antes do MesaTab mexer).
    static var originalAutohide: Bool {
        if let saved = UserDefaults.standard.dictionary(forKey: savedKey) { return saved["autohide"] as? Bool ?? false }
        return dockDefaults?.bool(forKey: "autohide") ?? false
    }

    /// Tamanho de ícone mais próximo do Dock do macOS (40, 48 ou 60).
    static var suggestedIconSize: Int {
        let tile = dockDefaults?.object(forKey: "tilesize") as? Double ?? 48
        return [40, 48, 60].min { abs(Double($0) - tile) < abs(Double($1) - tile) } ?? 48
    }

    /// Apps fixos do Dock do macOS, na ordem dele.
    static func pinnedAppPaths() -> [String] {
        guard let tiles = dockDefaults?.array(forKey: "persistent-apps") as? [[String: Any]] else { return [] }
        return tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any],
                  let file = data["file-data"] as? [String: Any],
                  let string = file["_CFURLString"] as? String else { return nil }
            let path = string.hasPrefix("file://") ? (URL(string: string)?.path ?? "") : string
            return path.isEmpty ? nil : normalize(path)
        }
    }

    static func normalize(_ path: String) -> String {
        var result = (path as NSString).standardizingPath
        while result.count > 1 && result.hasSuffix("/") { result.removeLast() }
        return result
    }

    static func hide() {
        let dock = dockDefaults
        if !isHiddenByUs {
            var saved: [String: Any] = ["autohide": dock?.bool(forKey: "autohide") ?? false]
            if let delay = dock?.object(forKey: "autohide-delay") as? Double { saved["delay"] = delay }
            UserDefaults.standard.set(saved, forKey: savedKey)
        }
        let alreadyHidden = dock?.bool(forKey: "autohide") == true
            && (dock?.object(forKey: "autohide-delay") as? Double) == hiddenDelay
        guard !alreadyHidden else { return }
        run("/usr/bin/defaults", "write", "com.apple.dock", "autohide", "-bool", "true")
        run("/usr/bin/defaults", "write", "com.apple.dock", "autohide-delay", "-float", "\(Int(hiddenDelay))")
        run("/usr/bin/killall", "Dock")
    }

    static func restore() {
        guard let saved = UserDefaults.standard.dictionary(forKey: savedKey) else { return }
        let autohide = saved["autohide"] as? Bool ?? false
        run("/usr/bin/defaults", "write", "com.apple.dock", "autohide", "-bool", autohide ? "true" : "false")
        if let delay = saved["delay"] as? Double {
            run("/usr/bin/defaults", "write", "com.apple.dock", "autohide-delay", "-float", "\(delay)")
        } else {
            run("/usr/bin/defaults", "delete", "com.apple.dock", "autohide-delay")
        }
        run("/usr/bin/killall", "Dock")
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    private static func run(_ tool: String, _ arguments: String...) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
