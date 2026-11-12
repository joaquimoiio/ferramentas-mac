import AppKit
import SwiftUI

/// `Faxina --list` imprime a análise no terminal (para conferir sem abrir a janela).
func printList() {
    let sampler = CPUSampler()
    _ = Analyzer.scan(sampler: sampler)
    Thread.sleep(forTimeInterval: 1)
    let s = Analyzer.scan(sampler: sampler)
    let exceptions = Prefs.exceptions.map { $0.lowercased() }
    func hidden(_ keys: String?...) -> Bool { keys.compactMap { $0?.lowercased() }.contains(where: exceptions.contains) }

    print("Faxina — análise em \(Int(s.duration * 1000)) ms · memória \(Fmt.bytes(s.memoryUsed)) de \(Fmt.bytes(s.memoryTotal))")
    print("\n== Apps sem janela ==")
    for app in s.idle where !hidden(app.bundleID, app.path, app.name) {
        print("  \(app.name) [\(app.pid)] \(Fmt.bytes(app.memory)) · aberto há \(Fmt.since(app.launchDate))\(app.hasStoredWindow ? " · janela minimizada ou escondida" : "")")
    }
    print("\n== Servidores em portas ==")
    for server in s.servers {
        print("  :\(server.port) \(server.command) [\(server.pid)] · \(Fmt.home(server.folder ?? "?")) · há \(Fmt.since(server.start))")
    }
    print("\n== Travados e órfãos == (detecção de roda colorida: \(s.unresponsiveSupported ? "ok" : "indisponível"))")
    for item in s.stuck {
        print("  [\(item.kind)] \(item.name) [\(item.pid)] \(item.detail)")
    }
    print("\n== Memória (top 10) ==")
    for group in s.usage.sorted(by: { $0.memory > $1.memory }).prefix(10) {
        print("  \(Fmt.bytes(group.memory).padding(toLength: 10, withPad: " ", startingAt: 0)) \(group.name) (\(group.pids.count) proc.)\(ProcessInfo.processInfo.environment["FAXINA_DEBUG"] != nil ? " " + group.key : "")")
    }
    print("\n== CPU (top 5) ==")
    for group in s.usage.sorted(by: { $0.cpu > $1.cpu }).prefix(5) {
        print("  \(String(format: "%5.1f%%", group.cpu)) \(group.name)")
    }
    print("\n== Inicialização ==")
    for item in s.launchItems {
        let state = item.isBroken ? "QUEBRADO" : item.isDisabled ? "desligado" : item.isLoaded ? "ligado" : "não carregado"
        print("  [\(item.scope.rawValue)] \(item.label): \(state)")
    }
}

/// `Faxina --snapshot <pasta>`: desenha cada seção da janela em PNG, fora da tela (para conferir o visual).
@MainActor
func snapshot(to folder: String) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let store = Store()
    store.start()
    var windows: [NSWindow] = []
    for section in Section.allCases {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 980, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ContentView(section: section).environmentObject(store))
        window.orderFrontRegardless()
        windows.append(window)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        MainActor.assumeIsolated {
            for (section, window) in zip(Section.allCases, windows) {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(section.rawValue).png"))
            }
            print("✓ \(folder)")
            exit(0)
        }
    }
    app.run()
}

/// `Faxina --selftest <app> <porta>`: usa os mesmos caminhos dos botões da janela para fechar um app sem janela
/// e encerrar um servidor, e confere se eles sumiram.
@MainActor
func selfTest(appName: String, port: Int) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let store = Store()
    store.refresh()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        MainActor.assumeIsolated {
            let idle = store.idle.first { $0.name == appName }
            let server = store.servers.first { $0.port == port }
            print("antes: app sem janela \(idle != nil ? "achado" : "NÃO achado"), servidor :\(port) \(server != nil ? "achado" : "NÃO achado")")
            if let idle { store.quitApp(pid: idle.pid) }
            if let server { store.terminate(pid: server.pid, name: server.command) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                MainActor.assumeIsolated {
                    let appGone = idle.map { !Proc.isAlive($0.pid) } ?? false
                    let serverGone = server.map { !Proc.isAlive($0.pid) } ?? false
                    print("depois: app \(appGone ? "fechou ✓" : "continua ✗"), servidor \(serverGone ? "encerrado ✓" : "continua ✗")")
                    exit(appGone && serverGone ? 0 : 1)
                }
            }
        }
    }
    app.run()
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--selftest"), index + 2 < arguments.count, let port = Int(arguments[index + 2]) {
    MainActor.assumeIsolated { selfTest(appName: arguments[index + 1], port: port) }
} else if arguments.contains("--list") {
    printList()
} else if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
    MainActor.assumeIsolated { snapshot(to: arguments[index + 1]) }
} else {
    FaxinaApp.main()
}
