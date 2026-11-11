import AppKit

/// Guarda a ordem em que os apps foram usados (mais recente primeiro).
@MainActor
final class MRUTracker {
    private(set) var pids: [pid_t] = []
    private var observer: NSObjectProtocol?

    init() {
        if let front = NSWorkspace.shared.frontmostApplication {
            pids = [front.processIdentifier]
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.touch(pid) }
        }
    }

    func touch(_ pid: pid_t) {
        pids.removeAll { $0 == pid }
        pids.insert(pid, at: 0)
        if pids.count > 200 { pids.removeLast() }
    }
}
