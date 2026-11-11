import AppKit

/// Esconde/restaura o Dock do macOS e lê a configuração dele.
///
/// Esconder = "ocultar automaticamente" com atraso enorme, então ele nunca aparece pelo mouse.
/// Mas o Mission Control sempre mostra o Dock do macOS; por isso, enquanto o MesaTab está no comando,
/// o Dock do macOS também fica mínimo e fora do caminho: na lateral esquerda, ícones de 16 px, sem apps
/// fixos ("static-only" = só apps abertos). Assim, no Mission Control, sobra só uma tirinha no canto esquerdo
/// em vez do Dock geral por cima do Dock da mesa (testado com filmagem quadro a quadro). Os apps abertos
/// continuam nele, então os badges de notificação continuam sendo lidos de lá.
/// Tudo o que é mudado fica guardado e volta exatamente como estava.
enum NativeDock {
    private static let savedKey = "nativeDockSaved"
    private static let domain = "com.apple.dock" as CFString
    static let finderPath = "/System/Library/CoreServices/Finder.app"

    /// Como o Dock do macOS fica enquanto o MesaTab está no comando.
    private static var takeover: [String: Any] {
        ["autohide": true, "autohide-delay": 1000.0, "persistent-apps": [Any](), "tilesize": 16.0,
         "static-only": true, "orientation": "left"]
    }

    private static var dockDefaults: UserDefaults? { UserDefaults(suiteName: "com.apple.dock") }

    static var isHiddenByUs: Bool { UserDefaults.standard.dictionary(forKey: savedKey) != nil }

    private static var saved: [String: Any]? { UserDefaults.standard.dictionary(forKey: savedKey) }

    /// "Ocultar automaticamente" original do Dock do macOS (antes do MesaTab mexer).
    static var originalAutohide: Bool {
        if let original = (saved?["values"] as? [String: Any])?["autohide"] as? Bool { return original }
        if let legacy = saved?["autohide"] as? Bool { return legacy }
        return dockDefaults?.bool(forKey: "autohide") ?? false
    }

    /// Tamanho de ícone mais próximo do Dock do macOS original (40, 48 ou 60).
    static var suggestedIconSize: Int {
        let tile = original("tilesize") as? Double ?? 48
        return [40, 48, 60].min { abs(Double($0) - tile) < abs(Double($1) - tile) } ?? 48
    }

    /// Apps fixos do Dock do macOS original, na ordem dele.
    static func pinnedAppPaths() -> [String] {
        guard let tiles = original("persistent-apps") as? [[String: Any]] else { return [] }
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

    /// Valor original de uma chave do Dock do macOS (o guardado, se o MesaTab já mexeu).
    private static func original(_ key: String) -> Any? {
        if let values = saved?["values"] as? [String: Any] { return values[key] }
        return CFPreferencesCopyAppValue(key as CFString, domain)
    }

    /// Guardado: "values" (chaves que existiam, com o valor original) e "absent" (chaves que não existiam).
    static func hide() {
        var values = (saved?["values"] as? [String: Any]) ?? [:]
        var absent = Set((saved?["absent"] as? [String]) ?? [])
        if let saved, saved["values"] == nil {   // versão 1.3.x: só guardava autohide/delay
            if let autohide = saved["autohide"] { values["autohide"] = autohide } else { absent.insert("autohide") }
            if let delay = saved["delay"] { values["autohide-delay"] = delay } else { absent.insert("autohide-delay") }
        }
        for key in takeover.keys where values[key] == nil && !absent.contains(key) {
            if let current = CFPreferencesCopyAppValue(key as CFString, domain) { values[key] = current } else { absent.insert(key) }
        }
        UserDefaults.standard.set(["values": values, "absent": Array(absent)], forKey: savedKey)
        backup(values)

        // Só reinicia o Dock se alguma coisa estiver diferente.
        let needsChange = takeover.contains { key, wanted in
            !isEqual(CFPreferencesCopyAppValue(key as CFString, domain), wanted)
        }
        guard needsChange else { return }
        for (key, value) in takeover {
            CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, domain)
        }
        CFPreferencesAppSynchronize(domain)
        restartDock()
    }

    static func restore() {
        guard let saved else { return }
        var values = saved["values"] as? [String: Any] ?? [:]
        var absent = saved["absent"] as? [String] ?? []
        if saved["values"] == nil {   // versão antiga
            if let autohide = saved["autohide"] { values["autohide"] = autohide } else { absent.append("autohide") }
            if let delay = saved["delay"] { values["autohide-delay"] = delay } else { absent.append("autohide-delay") }
        }
        for (key, value) in values { CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, domain) }
        for key in absent { CFPreferencesSetAppValue(key as CFString, nil, domain) }
        CFPreferencesAppSynchronize(domain)
        restartDock()
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    private static func isEqual(_ current: Any?, _ wanted: Any) -> Bool {
        guard let current else { return false }
        if let array = wanted as? [Any] { return (current as? [Any])?.count == array.count && array.isEmpty }
        if let text = wanted as? String { return (current as? String) == text }
        return (current as? NSObject)?.isEqual(wanted) ?? false
    }

    /// Cópia de segurança dos valores originais em ~/Library/Application Support/MesaTab.
    private static func backup(_ values: [String: Any]) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MesaTab")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0) {
            try? data.write(to: folder.appendingPathComponent("dock-original.plist"))
        }
    }

    private static func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
