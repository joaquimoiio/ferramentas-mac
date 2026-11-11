import AppKit

// Utilitários de linha de comando (úteis para depurar):
//   MesaTab --list     lista as janelas da mesa atual (--list --apps agrupa por app)
//   MesaTab --restore  devolve o ⌘+Tab original do macOS (caso o MesaTab tenha fechado de forma inesperada)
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
    print("⌘+Tab e Dock originais do macOS restaurados.")
    exit(0)
}

if arguments.contains("--dock") {
    MainActor.assumeIsolated {
        Settings.registerDefaults()
        let names = ["Nesta mesa", "Fixos", "Ocultos/minimizados"]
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
