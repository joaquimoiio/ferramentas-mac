import AppKit

/// Estado de uma "sessão" de ⌘+Tab: começa ao apertar ⌘+Tab e termina ao soltar o ⌘.
@MainActor
final class Switcher {
    private(set) var isActive = false
    private var entries: [SpaceApp] = []
    private var selected = 0
    private var pendingShow: DispatchWorkItem?
    private let mru: MRUTracker

    private lazy var panel: SwitcherPanel = {
        let panel = SwitcherPanel()
        panel.switcherView.onHover = { [weak self] index in self?.select(index) }
        panel.switcherView.onClick = { [weak self] index in
            self?.select(index)
            self?.confirm()
        }
        return panel
    }()

    init(mru: MRUTracker) {
        self.mru = mru
    }

    func begin(reverse: Bool) {
        if let front = NSWorkspace.shared.frontmostApplication { mru.touch(front.processIdentifier) }
        entries = WindowLister.appsOnCurrentSpace(mru: mru.pids)
        guard !entries.isEmpty else { return }
        isActive = true
        selected = entries.count > 1 ? (reverse ? entries.count - 1 : 1) : 0

        // Igual ao macOS: um ⌘+Tab rápido troca sem mostrar o painel.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.showPanel() }
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func step(_ delta: Int) {
        guard isActive, !entries.isEmpty else { return }
        selected = (selected + delta + entries.count) % entries.count
        showPanel()
    }

    func select(_ index: Int) {
        guard isActive, entries.indices.contains(index) else { return }
        selected = index
        panel.switcherView.selected = index
    }

    func confirm() {
        guard isActive else { return }
        let entry = entries.indices.contains(selected) ? entries[selected] : nil
        finish()
        if let entry { Focus.activate(entry) }
    }

    func cancel() {
        finish()
    }

    /// ⌘+Tab+Q fecha o app selecionado, como no macOS.
    func quitSelected() {
        guard isActive, entries.indices.contains(selected) else { return }
        entries[selected].app.terminate()
        removeSelected()
    }

    /// ⌘+Tab+H oculta o app selecionado, como no macOS.
    func hideSelected() {
        guard isActive, entries.indices.contains(selected) else { return }
        entries[selected].app.hide()
        removeSelected()
    }

    private func removeSelected() {
        entries.remove(at: selected)
        guard !entries.isEmpty else { return finish() }
        selected = min(selected, entries.count - 1)
        if panel.isVisible { panel.show(apps: entries.map(\.app), selected: selected) }
    }

    private func showPanel() {
        guard isActive else { return }
        pendingShow?.cancel()
        pendingShow = nil
        if panel.isVisible {
            panel.switcherView.selected = selected
        } else {
            panel.show(apps: entries.map(\.app), selected: selected)
        }
    }

    private func finish() {
        isActive = false
        pendingShow?.cancel()
        pendingShow = nil
        panel.orderOut(nil)
        entries = []
    }
}
