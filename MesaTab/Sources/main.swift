import AppKit

// Utilitários de linha de comando (úteis para depurar):
//   MesaTab --list     lista as janelas da mesa atual (--list --apps agrupa por app)
//   MesaTab --restore  devolve o ⌘+Tab, o Dock e o ⌘ direito do Rapoo originais (caso o MesaTab tenha fechado de forma inesperada)
let arguments = CommandLine.arguments

if arguments.contains("--list") {
    let separate = !arguments.contains("--apps")
    for item in WindowLister.items(separateWindows: separate, mru: []) {
        let size = separate ? "\t\(Int(item.size.width))x\(Int(item.size.height))" : "\tjanelas=\(item.windowIDs.count)"
        print("\(item.app.localizedName ?? "?")\t\(item.title)\(size)")
    }
    exit(0)
}

if arguments.contains("--restore") {
    PrivateAPI.setNativeCommandTab(enabled: true)
    NativeDock.restore()
    RapooKeyboard.set(false)
    print("⌘+Tab, Dock e ⌘ direito do Rapoo originais do macOS restaurados.")
    exit(0)
}

// Medição de velocidade das partes do ⌘+Tab que não dependem de permissão.
if arguments.contains("--bench") {
    func time(_ runs: Int = 200, _ block: () -> Void) -> String {
        var samples: [Double] = []
        for _ in 0..<runs {
            let start = DispatchTime.now().uptimeNanoseconds
            block()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        samples.sort()
        return String(format: "mediana %.2f ms | p95 %.2f ms | máx %.2f ms", samples[runs / 2], samples[runs * 95 / 100], samples.last!)
    }
    print("Lista de janelas na tela (CGWindowList):  " + time { _ = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) })
    print("Mesas atuais (SkyLight):                  " + time { _ = PrivateAPI.visibleSpaceIDs() })
    print("Janelas da mesa (SkyLight):               " + time { _ = PrivateAPI.visibleSpaceIDs().flatMap { PrivateAPI.windowIDs(inSpaces: $0) } })
    print("Método antigo (só 'na tela'):             " + time { _ = WindowLister.windowsOnCurrentSpace(filterBySpace: false) })
    print("Método novo (na tela + da mesa):          " + time { _ = WindowLister.windowsOnCurrentSpace() })
    print("Itens do ⌘+Tab por janela (sem títulos AX):" + time(50) { _ = WindowLister.items(separateWindows: true, mru: []) })
    print("Permissão de Gravação de Tela (checagem):  " + time { _ = CGPreflightScreenCaptureAccess() })
    exit(0)
}

// Observa a troca de mesa: a cada 30 ms compara o método antigo com o novo.
if let index = arguments.firstIndex(of: "--watch") {
    let seconds = index + 1 < arguments.count ? Double(arguments[index + 1]) ?? 5 : 5
    let start = Date()
    var last = ""
    func names(_ windows: [WindowInfo]) -> String {
        let apps = windows.compactMap { NSRunningApplication(processIdentifier: $0.pid)?.localizedName }
        return Array(NSOrderedSet(array: apps)).compactMap { $0 as? String }.joined(separator: ", ")
    }
    while Date().timeIntervalSince(start) < seconds {
        let spaces = PrivateAPI.visibleSpaceIDs()?.map(String.init).joined(separator: ",") ?? "?"
        let line = "mesa=\(spaces) | antigo: \(names(WindowLister.windowsOnCurrentSpace(filterBySpace: false))) | novo: \(names(WindowLister.windowsOnCurrentSpace()))"
        if line != last {
            print(String(format: "%6.0f ms  ", Date().timeIntervalSince(start) * 1000) + line)
            last = line
        }
        usleep(30_000)
    }
    exit(0)
}

if arguments.contains("--selftest") {
    try? FileManager.default.removeItem(at: Diagnostics.selfTestReport)
    DistributedNotificationCenter.default().postNotificationName(Diagnostics.selfTestNotification, object: nil, userInfo: nil, deliverImmediately: true)
    for _ in 0..<80 where !FileManager.default.fileExists(atPath: Diagnostics.selfTestReport.path) { usleep(100_000) }
    print((try? String(contentsOf: Diagnostics.selfTestReport, encoding: .utf8)) ?? "Sem relatório: o MesaTab está aberto?")
    exit(0)
}

if arguments.contains("--selftest-tab") {
    let before = (try? String(contentsOf: Diagnostics.perfLog, encoding: .utf8))?.count ?? 0
    DistributedNotificationCenter.default().postNotificationName(CommandTabSelfTest.notification, object: nil, userInfo: nil, deliverImmediately: true)
    usleep(5_500_000)
    let log = (try? String(contentsOf: Diagnostics.perfLog, encoding: .utf8)) ?? ""
    print(log.count > before ? String(log.dropFirst(before)) : "Sem registros: o MesaTab está aberto?")
    exit(0)
}

if arguments.contains("--selftest-dock") {
    try? FileManager.default.removeItem(at: DockSelfTest.report)
    try? FileManager.default.removeItem(at: DockSelfTest.screenshot)
    DistributedNotificationCenter.default().postNotificationName(DockSelfTest.notification, object: nil, userInfo: nil, deliverImmediately: true)
    for _ in 0..<120 where !FileManager.default.fileExists(atPath: DockSelfTest.report.path) { usleep(100_000) }
    print((try? String(contentsOf: DockSelfTest.report, encoding: .utf8)) ?? "Sem relatório: o MesaTab está aberto?")
    exit(0)
}

if arguments.contains("--film") {
    try? FileManager.default.removeItem(at: MissionControlFilm.output)
    let object: String? = arguments.contains("--trocar-mesa") ? "trocar-mesa" : nil
    DistributedNotificationCenter.default().postNotificationName(MissionControlFilm.notification, object: object, userInfo: nil, deliverImmediately: true)
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: MissionControlFilm.output.path) { usleep(100_000) }
    print(FileManager.default.fileExists(atPath: MissionControlFilm.output.path) ? MissionControlFilm.output.path : "Sem filme: o MesaTab está aberto?")
    exit(0)
}

if arguments.contains("--dock") {
    MainActor.assumeIsolated {
        Settings.registerDefaults()
        let names = ["Nesta mesa", "Fixos", "Ocultos/minimizados", "Lixeira"]
        for (index, section) in DockModel.build(status: DockStatusSnapshot(), icon: { _ in NSImage() }).enumerated() {
            print("[\(names[index])] " + section.map { "\($0.name)\($0.dot == .elsewhere ? " (outra mesa)" : "")" }.joined(separator: ", "))
        }
    }
    exit(0)
}

// Só uma instância por vez.
let bundleID = Bundle.main.bundleIdentifier ?? "com.joaquimoiio.MesaTab"
let pid = ProcessInfo.processInfo.processIdentifier
if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: { $0.processIdentifier != pid }) {
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
