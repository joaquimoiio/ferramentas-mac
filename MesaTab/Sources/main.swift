import AppKit

// Utilitários de linha de comando (úteis para depurar):
//   MesaTab --list     lista os apps com janelas na mesa atual
//   MesaTab --restore  devolve o ⌘+Tab original do macOS (caso o MesaTab tenha fechado de forma inesperada)
let arguments = CommandLine.arguments

if arguments.contains("--list") {
    for entry in WindowLister.appsOnCurrentSpace(mru: []) {
        print("\(entry.app.localizedName ?? "?")\tpid=\(entry.app.processIdentifier)\tjanelas=\(entry.windowIDs.count)")
    }
    exit(0)
}

if arguments.contains("--restore") {
    PrivateAPI.setNativeCommandTab(enabled: true)
    print("⌘+Tab original do macOS restaurado.")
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
