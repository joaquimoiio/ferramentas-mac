import AppKit

/// Estado de uma "sessão" de ⌘+Tab: começa ao apertar ⌘+Tab e termina ao soltar o ⌘.
@MainActor
final class Switcher {
    private(set) var isActive = false
    private var items: [SwitcherItem] = []
    private var selected = 0
    private var pendingShow: DispatchWorkItem?
    private let mru: MRUTracker
    private let thumbnails = ThumbnailStore()

    private lazy var panel: SwitcherPanel = {
        let panel = SwitcherPanel()
        panel.switcherView.onHover = { [weak self] index in self?.select(index) }
        panel.switcherView.onClick = { [weak self] index in
            self?.select(index)
            self?.confirm()
        }
        panel.switcherView.thumbnail = { [weak self] id in self?.thumbnails.images[id] }
        return panel
    }()

    init(mru: MRUTracker) {
        self.mru = mru
        thumbnails.onUpdate = { [weak self] in
            guard let self, self.isActive, self.panel.isVisible else { return }
            self.panel.switcherView.needsDisplay = true
        }
        // ⌘+Tab apertado durante a animação de troca de mesa: quando a troca termina,
        // a lista é refeita com as janelas da mesa nova.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceDidChange() }
        }
    }

    private var spaceObserver: NSObjectProtocol?

    private func spaceDidChange() {
        guard isActive else { return }
        let fresh = WindowLister.items(separateWindows: Settings.separateWindows, mru: mru.pids)
        Diagnostics.log("⌘+Tab: mesa mudou com o painel aberto → \(fresh.count) itens")
        guard !fresh.isEmpty else { return finish() }
        items = fresh
        selected = min(selected, items.count - 1)
        if previewsEnabled { thumbnails.refresh(items.compactMap(\.windowID)) }
        if panel.isVisible { presentPanel() }
    }

    /// Calculado uma vez por sessão (a checagem de permissão custa ~1,5 ms).
    private var previewsEnabled = false
    private var sessionStart: UInt64 = 0

    func begin(reverse: Bool) {
        sessionStart = Diagnostics.now()
        if let front = NSWorkspace.shared.frontmostApplication { mru.touch(front.processIdentifier) }
        items = WindowLister.items(separateWindows: Settings.separateWindows, mru: mru.pids)
        let listTime = Diagnostics.ms(since: sessionStart)
        guard !items.isEmpty else { return }
        isActive = true
        selected = items.count > 1 ? (reverse ? items.count - 1 : 1) : 0
        previewsEnabled = Settings.separateWindows && Settings.showPreviews && ThumbnailStore.hasPermission
        let spaces = PrivateAPI.visibleSpaceIDs()?.map(String.init).joined(separator: ",") ?? "?"
        Diagnostics.log("⌘+Tab: mesa=\(spaces) itens=\(items.count) lista=\(listTime)ms total=\(Diagnostics.ms(since: sessionStart))ms apps=[\(Set(items.map { $0.app.localizedName ?? "?" }).sorted().joined(separator: ", "))]")

        if previewsEnabled {
            // A janela selecionada primeiro, para a prévia dela aparecer antes.
            var ids = items.compactMap(\.windowID)
            if let current = items[selected].windowID {
                ids.removeAll { $0 == current }
                ids.insert(current, at: 0)
            }
            thumbnails.refresh(ids)
        }

        // Igual ao macOS: um ⌘+Tab rápido troca sem mostrar o painel.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.showPanel() }
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func step(_ delta: Int) {
        guard isActive, !items.isEmpty else { return }
        selected = (selected + delta + items.count) % items.count
        showPanel()
    }

    /// Setas ↑ ↓: muda de linha na grade, mantendo a coluna.
    func stepRow(_ delta: Int) {
        guard isActive, panel.isVisible else { return }
        let target = selected + delta * panel.switcherView.columns
        guard items.indices.contains(target) else { return }
        selected = target
        panel.switcherView.selected = target
    }

    func select(_ index: Int) {
        guard isActive, items.indices.contains(index) else { return }
        selected = index
        panel.switcherView.selected = index
    }

    func confirm() {
        guard isActive else { return }
        let item = items.indices.contains(selected) ? items[selected] : nil
        finish()
        if let item {
            let start = Diagnostics.now()
            Focus.activate(item)
            Diagnostics.log("foco: \(item.app.localizedName ?? "?") em \(Diagnostics.ms(since: start))ms (sessão \(Diagnostics.ms(since: sessionStart))ms)")
        }
    }

    func cancel() {
        finish()
    }

    /// ⌘+Tab+Q fecha o app selecionado, como no macOS.
    func quitSelected() {
        guard isActive, items.indices.contains(selected) else { return }
        let app = items[selected].app
        app.terminate()
        removeItems(of: app)
    }

    /// ⌘+Tab+H oculta o app selecionado, como no macOS.
    func hideSelected() {
        guard isActive, items.indices.contains(selected) else { return }
        let app = items[selected].app
        app.hide()
        removeItems(of: app)
    }

    private func removeItems(of app: NSRunningApplication) {
        items.removeAll { $0.app.processIdentifier == app.processIdentifier }
        guard !items.isEmpty else { return finish() }
        selected = min(selected, items.count - 1)
        if panel.isVisible { presentPanel() }
    }

    private func showPanel() {
        guard isActive else { return }
        pendingShow?.cancel()
        pendingShow = nil
        if panel.isVisible {
            panel.switcherView.selected = selected
        } else {
            presentPanel()
        }
    }

    private func presentPanel() {
        // No modo por app (só ícones) cabem mais por linha, como no ⌘+Tab do macOS.
        let maxColumns = Settings.separateWindows ? Settings.maxPerRow : 8
        let start = Diagnostics.now()
        panel.show(items: items, selected: selected, previews: previewsEnabled,
                   wideCards: Settings.separateWindows, maxColumns: maxColumns)
        Diagnostics.log("painel: desenhado em \(Diagnostics.ms(since: start))ms, visível \(Diagnostics.ms(since: sessionStart))ms após o ⌘+Tab")
    }

    private func finish() {
        isActive = false
        pendingShow?.cancel()
        pendingShow = nil
        panel.orderOut(nil)
        items = []
    }
}
