import AppKit

/// Liga tudo do Dock da mesa: atualização, ocultar automaticamente, cliques e menu.
@MainActor
final class DockController {
    private var panel = DockPanel()
    private var tooltip = DockTooltip()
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
        wirePanel()
    }

    private func wirePanel() {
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
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in names {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    MainActor.assumeIsolated { self?.refreshIfShown() }
                }
            }
            observers.append((workspace, token))
        }
        let spaceToken = workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceDidChange() }
        }
        observers.append((workspace, spaceToken))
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

    // MARK: - Troca de mesa

    private var spaceChangeWork: DispatchWorkItem?

    /// Ao trocar de mesa: o Dock desce na hora e, quando a animação da troca termina,
    /// sobe de novo já atualizado se o mouse ainda estiver embaixo (ou se ele fica sempre visível).
    private func spaceDidChange() {
        // Dentro do Mission Control o Dock fica na tela: só troca o conteúdo para a mesa nova
        // (algumas vezes, porque a lista de janelas termina de mudar durante a animação).
        if inMissionControl {
            Diagnostics.log("dock: mesa mudou dentro do Mission Control")
            for delay in [0.05, 0.25, 0.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.inMissionControl else { return }
                        if self.isShown { self.ensurePanelOnAllSpaces(); self.panel.alphaValue = 1 }
                        self.show(animated: false)
                        self.refresh()
                    }
                }
            }
            return
        }
        let wasShown = isShown
        if wasShown { hide() }
        spaceChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                if !Settings.dockAutohide || (wasShown && self.mouseIsAtDock()) || self.mouseIsAtBottomEdge() {
                    self.show()
                }
            }
        }
        spaceChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Mouse na faixa onde o Dock fica (para quem estava com ele aberto ao trocar de mesa).
    private func mouseIsAtDock() -> Bool {
        guard let screen else { return false }
        let mouse = NSEvent.mouseLocation
        let height = panel.dockView.preferredSize.height
        return mouse.y <= screen.frame.minY + height + 16 && screen.frame.contains(NSPoint(x: mouse.x, y: screen.frame.midY))
    }

    private func mouseIsAtBottomEdge() -> Bool {
        guard let screen else { return false }
        let mouse = NSEvent.mouseLocation
        return mouse.y <= screen.frame.minY + 1 && mouse.x >= screen.frame.minX && mouse.x <= screen.frame.maxX
    }

    // MARK: - Mission Control

    private var inMissionControl = false

    /// 3 dedos para cima/baixo: o Dock da mesa aparece junto (no lugar do Dock geral do macOS)
    /// e some ao sair, a não ser que o mouse esteja nele ou ele fique sempre visível.
    func setMissionControl(_ active: Bool) {
        guard isRunning else { return }
        inMissionControl = active
        if active {
            show(animated: false)
            panel.orderFrontRegardless()
        } else if Settings.dockAutohide && !mouseIsAtDock() {
            hide(animated: false)
        }
    }

    // MARK: - Diagnóstico

    var debugHold = false

    func debugShow() {
        debugHold = true
        show(animated: false)
    }

    func debugState() -> String {
        let model = DockModel.build(status: status, icon: icon(for:))
            .map { $0.map(\.name).joined(separator: ", ") }.joined(separator: " | ")
        return "visível=\(isShown) desenhado=[\(panel.dockView.summary)] modelo=[\(model)]"
    }

    var debugPanelInfo: String {
        "janela=\(panel.windowNumber) nível=\(panel.level.rawValue) naTela=\(panel.isVisible) alpha=\(panel.alphaValue) frame=\(NSStringFromRect(panel.frame))"
    }

    // MARK: - Mesas

    /// A barra é de todas as mesas (`canJoinAllSpaces`), mas o macOS às vezes a prende a uma mesa só
    /// (visto em 18/11/2026: ficou só na mesa 1 e sumiu da mesa 2). Se a mesa da frente não está entre as
    /// mesas da barra, joga a barra fora e cria outra, que nasce de novo em todas as mesas.
    private func ensurePanelOnAllSpaces() {
        guard let visible = PrivateAPI.visibleSpaceIDs(), let stuck = stuckSpaces(of: panel, visible: visible) else { return }
        Diagnostics.log("dock: barra presa nas mesas \(stuck) (na frente: \(visible)); recriando")
        tooltip.close()
        panel.close()
        panel = DockPanel()
        tooltip = DockTooltip()
        wirePanel()
        lastSignature = ""
        refresh(force: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if let still = stuckSpaces(of: panel, visible: visible) {
            Diagnostics.log("dock: barra nova também presa em \(still)")
        }
    }

    /// Mesas da janela, se nenhuma delas está na frente (nil = está tudo certo ou não deu para saber).
    private func stuckSpaces(of window: NSWindow, visible: [UInt64]) -> [UInt64]? {
        guard window.windowNumber > 0,
              let spaces = PrivateAPI.spaceIDs(ofWindow: CGWindowID(window.windowNumber)), !spaces.isEmpty,
              Set(spaces).isDisjoint(with: visible) else { return nil }
        return spaces
    }

    // MARK: - Mostrar / esconder

    private func show(animated: Bool = true) {
        guard !isShown else { return }
        isShown = true
        lastInside = Date()
        ensurePanelOnAllSpaces()
        refresh(force: true)
        pollStatus()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollStatus() }
        }
        let final = panel.frame
        guard animated else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }
        // Sobe de baixo da tela.
        panel.setFrame(final.offsetBy(dx: 0, dy: -(final.height + 8)), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(final, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func hide(animated: Bool = true) {
        guard isShown else { return }
        isShown = false
        statusTimer?.invalidate()
        statusTimer = nil
        tooltip.orderOut(nil)
        guard animated else {
            panel.orderOut(nil)
            panel.alphaValue = 0
            return
        }
        let down = panel.frame.offsetBy(dx: 0, dy: -(panel.frame.height + 8))
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(down, display: true)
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
        let atBottomEdge = mouse.y <= screen.frame.minY + 1 && mouse.x >= screen.frame.minX && mouse.x <= screen.frame.maxX
        if !isShown {
            if atBottomEdge { show() }
        } else if inMissionControl || debugHold || atBottomEdge || panel.frame.insetBy(dx: -12, dy: -12).contains(mouse) {
            // Na borda de baixo (mesmo fora da barra) conta como "dentro": senão ela some e volta sem parar.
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
        case .trash:
            NSWorkspace.shared.open(DockModel.trashURL)
            return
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
        if entry.kind == .trash {
            let empty = ClosureMenuItem("Esvaziar Lixeira…") { [weak self] in self?.emptyTrash() }
            empty.isEnabled = DockModel.trashIsFull
            menu.addItem(empty)
            menu.popUp(positioning: nil, at: panel.dockView.convert(event.locationInWindow, from: nil), in: panel.dockView)
            return
        }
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

extension DockController {
    /// Esvazia a Lixeira pelo Finder, depois de confirmar (não dá para desfazer).
    fileprivate func emptyTrash() {
        let alert = NSAlert()
        alert.messageText = "Esvaziar a Lixeira?"
        alert.informativeText = "Os itens serão apagados para sempre. Não dá para desfazer."
        alert.addButton(withTitle: "Esvaziar")
        alert.addButton(withTitle: "Cancelar")
        alert.alertStyle = .warning
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(&error)
        if let error { Diagnostics.log("lixeira: erro ao esvaziar \(error)") }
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
