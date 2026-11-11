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
    }

    private var previewsEnabled: Bool {
        Settings.separateWindows && Settings.showPreviews && ThumbnailStore.hasPermission
    }

    func begin(reverse: Bool) {
        if let front = NSWorkspace.shared.frontmostApplication { mru.touch(front.processIdentifier) }
        items = WindowLister.items(separateWindows: Settings.separateWindows, mru: mru.pids)
        guard !items.isEmpty else { return }
        isActive = true
        selected = items.count > 1 ? (reverse ? items.count - 1 : 1) : 0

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
        if let item { Focus.activate(item) }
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
        panel.show(items: items, selected: selected, previews: previewsEnabled,
                   wideCards: Settings.separateWindows, maxColumns: maxColumns)
    }

    private func finish() {
        isActive = false
        pendingShow?.cancel()
        pendingShow = nil
        panel.orderOut(nil)
        items = []
    }
}
