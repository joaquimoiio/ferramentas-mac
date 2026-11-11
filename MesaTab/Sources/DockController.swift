import AppKit

/// Liga tudo do Dock da mesa: atualização, ocultar automaticamente, cliques e menu.
@MainActor
final class DockController {
    private let panel = DockPanel()
    private let tooltip = DockTooltip()
    private var status = DockStatusSnapshot()
    private var statusInFlight = false
    private let statusQueue = DispatchQueue(label: "MesaTab.DockStatus", qos: .utility)

    private var refreshTimer: Timer?
    private var statusTimer: Timer?
    private var mouseTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var iconCache: [String: NSImage] = [:]
    private var lastSignature = ""
    private var isShown = false
    private var lastInside = Date()
    private(set) var isRunning = false

    private var screen: NSScreen? { NSScreen.screens.first }

    init() {
        panel.dockView.onClick = { [weak self] entry in self?.open(entry) }
        panel.dockView.onRightClick = { [weak self] entry, event in self?.showMenu(for: entry, event: event) }
        panel.dockView.onHover = { [weak self] entry, rect in
            guard let self else { return }
            if let entry { self.tooltip.show(entry.tooltip, above: rect) } else { self.tooltip.orderOut(nil) }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true

        let workspace = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in names {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // Na troca de mesa as janelas só aparecem na lista depois da animação.
                let delay = note.name == NSWorkspace.activeSpaceDidChangeNotification ? 0.35 : 0.1
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    MainActor.assumeIsolated { self?.refreshIfShown() }
                }
            }
            observers.append((workspace, token))
        }
        let screenToken = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.placePanel() }
        }
        observers.append((NotificationCenter.default, screenToken))

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfShown() }
        }

        if Settings.dockAutohide {
            mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.trackMouse() }
            }
        } else {
            show(animated: false)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        [refreshTimer, statusTimer, mouseTimer].forEach { $0?.invalidate() }
        refreshTimer = nil
        statusTimer = nil
        mouseTimer = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        isShown = false
        tooltip.orderOut(nil)
        panel.orderOut(nil)
    }

    /// Reaplica as preferências (tamanho, ocultar automaticamente, apps fixos).
    func reload() {
        guard isRunning else { return }
        stop()
        lastSignature = ""
        start()
    }

    // MARK: - Mostrar / esconder

    private func show(animated: Bool = true) {
        guard !isShown else { return }
        isShown = true
        lastInside = Date()
        refresh(force: true)
        pollStatus()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollStatus() }
        }
        panel.alphaValue = animated ? 0 : 1
        panel.orderFrontRegardless()
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                panel.animator().alphaValue = 1
            }
        }
    }

    private func hide() {
        guard isShown else { return }
        isShown = false
        statusTimer?.invalidate()
        statusTimer = nil
        tooltip.orderOut(nil)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    /// Ocultar automaticamente: aparece ao encostar o mouse na borda de baixo, some ao sair.
    private func trackMouse() {
        guard let screen else { return }
        let mouse = NSEvent.mouseLocation
        if !isShown {
            if mouse.y <= screen.frame.minY + 1 && mouse.x >= screen.frame.minX && mouse.x <= screen.frame.maxX {
                show()
            }
        } else if panel.frame.insetBy(dx: -12, dy: -12).contains(mouse) {
            lastInside = Date()
        } else if Date().timeIntervalSince(lastInside) > 0.4 {
            hide()
        }
    }

    // MARK: - Conteúdo

    private func refreshIfShown() {
        if isShown { refresh() }
    }

    private func refresh(force: Bool = false) {
        let sections = DockModel.build(status: status, icon: icon(for:))
        let size = Settings.dockIconSize
        let signature = "\(size)#" + sections.map { $0.map(\.signature).joined(separator: ",") }.joined(separator: "/")
        guard force || signature != lastSignature else { return }
        lastSignature = signature
        panel.dockView.update(sections: sections, iconSize: CGFloat(size))
        placePanel()
    }

    private func placePanel() {
        guard let screen else { return }
        panel.place(on: screen)
    }

    private func icon(for path: String) -> NSImage {
        if let cached = iconCache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        iconCache[path] = image
        return image
    }

    /// Badges e janelas minimizadas, lidos pela Acessibilidade em segundo plano.
    private func pollStatus() {
        guard !statusInFlight, AXIsProcessTrusted() else { return }
        statusInFlight = true
        let pids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isHidden && !$0.isTerminated }
            .map(\.processIdentifier)
        let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier

        statusQueue.async { [weak self] in
            var snapshot = DockStatusSnapshot()
            if let dockPID { snapshot.badges = AXHelper.dockBadges(dockPID: dockPID) }
            for pid in pids {
                let count = AXHelper.minimizedCount(pid: pid)
                if count > 0 { snapshot.minimized[pid] = count }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.statusInFlight = false
                    guard snapshot != self.status else { return }
                    self.status = snapshot
                    self.refreshIfShown()
                }
            }
        }
    }

    // MARK: - Ações

    private func open(_ entry: DockEntry) {
        tooltip.orderOut(nil)
        switch entry.kind {
        case .desk:
            guard let app = entry.app else { return }
            var ids = entry.windowIDs
            // Clicar no app que já está na frente alterna entre as janelas dele nesta mesa.
            if app.isActive && ids.count > 1 { ids = Array(ids.dropFirst()) + [ids[0]] }
            Focus.activate(SwitcherItem(app: app, windowIDs: ids, title: "", size: .zero))
        case .hidden:
            entry.app?.unhide()
            launch(entry)
        case .minimized:
            if let app = entry.app, !AXHelper.restoreMinimized(app) { launch(entry) }
        case .launcher:
            if let app = entry.app, !app.isTerminated {
                if app.isHidden {
                    app.unhide()
                } else if entry.minimizedCount > 0, AXHelper.restoreMinimized(app) {
                    return
                }
            }
            launch(entry)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.refreshIfShown() }
        }
    }

    private func launch(_ entry: DockEntry) {
        guard let url = entry.path.map(URL.init(fileURLWithPath:)) ?? entry.app?.bundleURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func showMenu(for entry: DockEntry, event: NSEvent) {
        tooltip.orderOut(nil)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let running = entry.app.map { !$0.isTerminated } ?? false

        menu.addItem(ClosureMenuItem(running ? "Mostrar" : "Abrir") { [weak self] in self?.open(entry) })
        if let path = entry.path, path != NativeDock.finderPath {
            menu.addItem(.separator())
            if entry.isPinned {
                menu.addItem(ClosureMenuItem("Remover do Dock") { [weak self] in
                    Settings.dockPinned.removeAll { NativeDock.normalize($0) == path }
                    self?.refresh(force: true)
                })
            } else {
                menu.addItem(ClosureMenuItem("Manter no Dock") { [weak self] in
                    Settings.dockPinned.append(path)
                    self?.refresh(force: true)
                })
            }
        }
        if running, let app = entry.app {
            menu.addItem(.separator())
            if !app.isHidden { menu.addItem(ClosureMenuItem("Ocultar") { app.hide() }) }
            menu.addItem(ClosureMenuItem("Sair") { app.terminate() })
        }
        menu.popUp(positioning: nil, at: panel.dockView.convert(event.locationInWindow, from: nil), in: panel.dockView)
    }
}

/// Item de menu que executa um bloco.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) não usado") }

    @objc private func invoke() { handler() }
}
