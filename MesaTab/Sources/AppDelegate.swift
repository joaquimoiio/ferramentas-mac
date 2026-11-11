import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let mru = MRUTracker()
    private lazy var switcher = Switcher(mru: mru)
    private var keyTap: KeyTap?
    private var retryTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []

    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private lazy var permissionItem = NSMenuItem(title: "Abrir ajustes de Acessibilidade…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
    private lazy var loginItem = NSMenuItem(title: "Abrir ao iniciar o Mac", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupSignalHandlers()
        enableLaunchAtLoginOnFirstRun()
        startWhenAllowed()
    }

    func applicationWillTerminate(_ notification: Notification) {
        keyTap?.stop()
        PrivateAPI.setNativeCommandTab(enabled: true)
    }

    // MARK: - Início

    private func startWhenAllowed() {
        if tryStart() { return }
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                if self?.tryStart() ?? true { timer.invalidate() }
            }
        }
    }

    private func tryStart() -> Bool {
        defer { refreshMenu() }
        guard AXIsProcessTrusted() else { return false }
        let tap = KeyTap(switcher: switcher)
        guard tap.start() else { return false }
        keyTap = tap
        // Só desliga o ⌘+Tab do macOS depois que o nosso já está funcionando.
        PrivateAPI.setNativeCommandTab(enabled: false)
        return true
    }

    private func setupSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT, SIGHUP] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Abrir ao iniciar

    private func enableLaunchAtLoginOnFirstRun() {
        let key = "launchAtLoginConfigured"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        try? SMAppService.mainApp.register()
        UserDefaults.standard.set(true, forKey: key)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
        refreshMenu()
    }

    // MARK: - Menu na barra

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "MesaTab")
        image?.isTemplate = true
        item.button?.image = image

        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        permissionItem.target = self
        loginItem.target = self
        menu.addItem(statusLine)
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Sair do MesaTab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
    }

    private func refreshMenu() {
        let running = keyTap != nil
        statusLine.title = running ? "Ativo: ⌘+Tab mostra só esta mesa" : "Aguardando permissão de Acessibilidade"
        permissionItem.isHidden = running
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
