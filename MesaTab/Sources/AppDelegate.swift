import AppKit
import Carbon
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let mru = MRUTracker()
    private lazy var switcher = Switcher(mru: mru)
    private var keyTap: KeyTap?
    private var retryTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private let dock = DockController()
    private let altGr = RapooAltGr()
    private var isLoggingOut = false

    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private lazy var accessibilityItem = menuItem("Abrir ajustes de Acessibilidade…", #selector(openAccessibilitySettings))
    private lazy var separateItem = menuItem("Mostrar cada janela separada", #selector(toggleSeparateWindows))
    private lazy var previewsItem = menuItem("Mostrar prévia das janelas", #selector(togglePreviews))
    private lazy var screenRecordingItem = menuItem("Liberar Gravação de Tela para as prévias…", #selector(requestScreenRecording))
    private lazy var loginItem = menuItem("Abrir ao iniciar o Mac", #selector(toggleLaunchAtLogin))
    private lazy var altGrItem = menuItem("⌘ direito do Rapoo como AltGr (? e /)", #selector(toggleAltGr))
    private lazy var perRowItem: NSMenuItem = {
        let item = NSMenuItem(title: "Janelas por linha", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for count in [3, 4, 5] {
            let option = menuItem("Até \(count)", #selector(setMaxPerRow(_:)))
            option.tag = count
            submenu.addItem(option)
        }
        item.submenu = submenu
        return item
    }()
    private lazy var dockItem = menuItem("Dock da mesa", #selector(toggleDock))
    private lazy var dockAutohideItem = menuItem("Ocultar o Dock automaticamente", #selector(toggleDockAutohide))
    private lazy var dockPinnedItem = menuItem("Mostrar apps fixos no Dock", #selector(toggleDockPinned))
    private lazy var dockSizeItem: NSMenuItem = {
        let item = NSMenuItem(title: "Tamanho do Dock", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (title, size) in [("Pequeno", 40), ("Médio", 48), ("Grande", 60)] {
            let option = menuItem(title, #selector(setDockSize(_:)))
            option.tag = size
            submenu.addItem(option)
        }
        item.submenu = submenu
        return item
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()
        AXHelper.configureTimeout()
        setupStatusItem()
        setupSignalHandlers()
        enableLaunchAtLoginOnFirstRun()
        startDockIfEnabled()
        if Settings.rapooAltGr { altGr.start() }
        startWhenAllowed()
        // `MesaTab --selftest` pede ao app aberto (que tem Acessibilidade) para rodar o autoteste.
        DistributedNotificationCenter.default().addObserver(forName: Diagnostics.selfTestNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.selfTest = SpaceSwitchSelfTest()
                self?.selfTest?.run()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: DockSelfTest.notification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dockSelfTest = DockSelfTest(dock: self.dock, missionControl: self.missionControl)
                self.dockSelfTest?.run()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: MissionControlFilm.notification, object: nil, queue: .main) { [weak self] note in
            let switchDesk = note.object as? String == "trocar-mesa"
            MainActor.assumeIsolated {
                let film = MissionControlFilm()
                film.switchDeskInside = switchDesk
                film.dockState = { [weak self] in self?.dock.debugState() ?? "" }
                film.run()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: CommandTabSelfTest.notification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CommandTabSelfTest.run() }
        }
    }

    private var selfTest: SpaceSwitchSelfTest?
    private var dockSelfTest: DockSelfTest?
    private let missionControl = MissionControlObserver()

    func applicationWillTerminate(_ notification: Notification) {
        keyTap?.stop()
        PrivateAPI.setNativeCommandTab(enabled: true)
        dock.stop()
        // Ao sair pelo menu, o Dock do macOS volta. No logout/desligar fica como está,
        // para não piscar o Dock do macOS no próximo login.
        if !isLoggingOut { NativeDock.restore() }
        // Ao sair, o ⌘ direito do Rapoo volta a ser ⌘ (no logout tanto faz: o próximo login liga de novo).
        if !isLoggingOut { altGr.stop(waitUntilDone: true) }
    }

    // MARK: - Teclado Rapoo

    @objc private func toggleAltGr() {
        Settings.rapooAltGr.toggle()
        if Settings.rapooAltGr { altGr.start() } else { altGr.stop() }
        refreshMenu()
    }

    // MARK: - Dock da mesa

    private func startDockIfEnabled() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLoggingOut = true }
        }
        guard Settings.dockEnabled else { return }
        NativeDock.hide()
        dock.start()
    }

    @objc private func toggleDock() {
        Settings.dockEnabled.toggle()
        if Settings.dockEnabled {
            NativeDock.hide()
            dock.start()
        } else {
            dock.stop()
            NativeDock.restore()
        }
        refreshMenu()
    }

    @objc private func toggleDockAutohide() {
        Settings.dockAutohide.toggle()
        dock.reload()
        refreshMenu()
    }

    @objc private func toggleDockPinned() {
        Settings.dockShowPinned.toggle()
        dock.reload()
        refreshMenu()
    }

    @objc private func setDockSize(_ sender: NSMenuItem) {
        Settings.dockIconSize = sender.tag
        dock.reload()
        refreshMenu()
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
        startWatchdog()
        missionControl.onChange = { [weak self] active in self?.dock.setMissionControl(active) }
        missionControl.start()
        askScreenRecordingOnce()
        return true
    }

    // MARK: - Vigia do ⌘+Tab

    private var watchdogTimer: Timer?

    /// O ⌘+Tab nativo mora no processo do Dock; quando o Dock reinicia (ou o Mac acorda) ele pode voltar.
    /// A cada 0,25 s, e logo após esses eventos, confere e desliga de novo. Também religa a nossa captura
    /// de teclado se o macOS a tiver desligado.
    private func startWatchdog() {
        guard watchdogTimer == nil else { return }
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.enforceCommandTab(reason: "vigia") }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.dock" else { return }
            // O Dock leva um instante para registrar os atalhos dele; confere logo e de novo depois.
            for delay in [0.0, 0.5, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    MainActor.assumeIsolated { self?.enforceCommandTab(reason: "Dock reiniciou") }
                }
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.enforceCommandTab(reason: "Mac acordou/sessão") }
            }
        }
    }

    /// Se o "Secure Input" está ligado agora (campo de senha em foco, Terminal com Entrada Segura...).
    private var secureInputActive = false

    private func enforceCommandTab(reason: String) {
        guard let keyTap else { return }
        if keyTap.ensureEnabled() {
            Diagnostics.log("vigia: captura de teclado estava desligada pelo macOS → religada (\(reason))")
        }
        // Com o Secure Input ligado, o macOS não entrega as teclas à nossa captura: o ⌘+Tab
        // ficaria morto. Enquanto isso durar, o ⌘+Tab do macOS volta; quando acabar, sai de novo.
        let secure = IsSecureEventInputEnabled()
        if secure != secureInputActive {
            secureInputActive = secure
            let owner = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
            if secure {
                switcher.cancel()
                PrivateAPI.setNativeCommandTab(enabled: true)
                Diagnostics.log("vigia: Secure Input ligado (app na frente: \(owner)) → ⌘+Tab do macOS devolvido")
            } else {
                Diagnostics.log("vigia: Secure Input desligado → ⌘+Tab do MesaTab de volta")
            }
        }
        if secure {
            if PrivateAPI.isNativeCommandTabEnabled() == false { PrivateAPI.setNativeCommandTab(enabled: true) }
            return
        }
        if PrivateAPI.isNativeCommandTabEnabled() == true {
            PrivateAPI.setNativeCommandTab(enabled: false)
            Diagnostics.log("vigia: ⌘+Tab nativo tinha voltado → desligado de novo (\(reason))")
        }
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

    // MARK: - Gravação de Tela (só para as prévias)

    /// Pede a permissão uma única vez, se as prévias estiverem ligadas.
    private func askScreenRecordingOnce() {
        let key = "screenRecordingAsked"
        guard Settings.separateWindows, Settings.showPreviews, !ThumbnailStore.hasPermission,
              !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        CGRequestScreenCaptureAccess()
    }

    @objc private func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleSeparateWindows() {
        Settings.separateWindows.toggle()
        refreshMenu()
    }

    @objc private func setMaxPerRow(_ sender: NSMenuItem) {
        Settings.maxPerRow = sender.tag
        refreshMenu()
    }

    @objc private func togglePreviews() {
        Settings.showPreviews.toggle()
        if Settings.showPreviews && !ThumbnailStore.hasPermission { requestScreenRecording() }
        refreshMenu()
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

    private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "MesaTab")
        image?.isTemplate = true
        item.button?.image = image

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(accessibilityItem)
        menu.addItem(.separator())
        menu.addItem(separateItem)
        menu.addItem(previewsItem)
        menu.addItem(screenRecordingItem)
        menu.addItem(perRowItem)
        menu.addItem(.separator())
        menu.addItem(dockItem)
        menu.addItem(dockAutohideItem)
        menu.addItem(dockPinnedItem)
        menu.addItem(dockSizeItem)
        menu.addItem(.separator())
        menu.addItem(altGrItem)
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
        accessibilityItem.isHidden = running
        separateItem.state = Settings.separateWindows ? .on : .off
        previewsItem.state = Settings.showPreviews ? .on : .off
        previewsItem.isEnabled = Settings.separateWindows
        screenRecordingItem.isHidden = !(Settings.separateWindows && Settings.showPreviews) || ThumbnailStore.hasPermission
        perRowItem.isEnabled = Settings.separateWindows
        dockItem.state = Settings.dockEnabled ? .on : .off
        dockAutohideItem.state = Settings.dockAutohide ? .on : .off
        dockPinnedItem.state = Settings.dockShowPinned ? .on : .off
        for item in [dockAutohideItem, dockPinnedItem, dockSizeItem] { item.isEnabled = Settings.dockEnabled }
        for option in dockSizeItem.submenu?.items ?? [] {
            option.state = option.tag == Settings.dockIconSize ? .on : .off
        }
        for option in perRowItem.submenu?.items ?? [] {
            option.state = option.tag == Settings.maxPerRow ? .on : .off
        }
        altGrItem.state = altGr.isRunning ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
