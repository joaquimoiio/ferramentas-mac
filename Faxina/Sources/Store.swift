import AppKit
import SwiftUI

/// Registro das ações em ~/Library/Logs/Faxina/faxina.log.
enum Log {
    private static let url: URL = {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Faxina")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("faxina.log")
    }()

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           (attributes[.size] as? Int ?? 0) > 512 * 1024 {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

enum Prefs {
    private static let exceptionsKey = "exceptions"

    /// Exceções: bundle ID, caminho do programa, nome ou rótulo do item de inicialização.
    static var exceptions: [String] {
        get { UserDefaults.standard.stringArray(forKey: exceptionsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: exceptionsKey) }
    }
}

enum Pending: Equatable {
    case closing
    case didNotClose
}

@MainActor
final class Store: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var exceptions = Prefs.exceptions
    @Published private(set) var pending: [pid_t: Pending] = [:]
    @Published private(set) var lastUpdate: Date?
    @Published var message: String?

    private let sampler = CPUSampler()
    private let queue = DispatchQueue(label: "Faxina.scan", qos: .userInitiated)
    private var scanning = false
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    // Listas já sem as exceções.
    var idle: [IdleApp] { snapshot.idle.filter { !isException($0.bundleID, $0.path, $0.name) } }
    var servers: [Server] { snapshot.servers.filter { !isException(nil, $0.appPath ?? $0.path, $0.name) } }
    var stuck: [StuckItem] { snapshot.stuck.filter { !isException(nil, Proc.appBundle(containing: $0.path) ?? $0.path, $0.name) } }
    var usage: [UsageGroup] { snapshot.usage.filter { !isException($0.bundleID, $0.path, $0.name) } }
    var launchItems: [LaunchItem] { snapshot.launchItems.filter { !isException(nil, $0.label, $0.label) } }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        let sampler = self.sampler
        queue.async {
            let snapshot = Analyzer.scan(sampler: sampler)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.snapshot = snapshot
                    self.lastUpdate = Date()
                    self.scanning = false
                    // Esquece pendências de processos que já fecharam.
                    self.pending = self.pending.filter { Proc.isAlive($0.key) }
                }
            }
        }
    }

    // MARK: Exceções

    func isException(_ bundleID: String?, _ path: String?, _ name: String) -> Bool {
        let keys = [bundleID, path, name].compactMap { $0?.lowercased() }
        return exceptions.contains { keys.contains($0.lowercased()) }
    }

    func addException(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !exceptions.contains(trimmed) else { return }
        exceptions.append(trimmed)
        Prefs.exceptions = exceptions
        Log.write("exceção adicionada: \(trimmed)")
    }

    func removeException(_ key: String) {
        exceptions.removeAll { $0 == key }
        Prefs.exceptions = exceptions
        Log.write("exceção removida: \(key)")
    }

    // MARK: Fechar apps e processos

    /// Igual a ⌘Q: o app pode perguntar se quer salvar. Se não fechar em 10 s, oferece forçar.
    func quitApp(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        Log.write("fechar app: \(app.localizedName ?? "?") (\(pid))")
        pending[pid] = .closing
        app.terminate()
        watch(pid: pid, timeout: 10)
    }

    func quitApps(_ pids: [pid_t]) {
        pids.forEach(quitApp)
    }

    /// Encerrar processo com SIGTERM (pede para sair). Se não sair em 3 s, oferece forçar.
    func terminate(pid: pid_t, name: String) {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            quitApp(pid: pid)
            return
        }
        Log.write("encerrar processo: \(name) (\(pid))")
        pending[pid] = .closing
        kill(pid, SIGTERM)
        watch(pid: pid, timeout: 3)
    }

    /// Encerra todos os processos de um grupo (ex.: o app inteiro com os ajudantes).
    func terminate(group: UsageGroup) {
        if group.isApp, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == group.path }) {
            quitApp(pid: app.processIdentifier)
        } else {
            group.pids.forEach { terminate(pid: $0, name: group.name) }
        }
    }

    /// Forçar (SIGKILL / Forçar Encerrar). Sempre com confirmação.
    func forceQuit(pid: pid_t, name: String) {
        guard confirm("Forçar o encerramento de \(name)?",
                      "O que não estiver salvo nele será perdido.", button: "Forçar Encerrar") else { return }
        Log.write("forçar: \(name) (\(pid))")
        if let app = NSRunningApplication(processIdentifier: pid), app.forceTerminate() {
            // ok
        } else {
            kill(pid, SIGKILL)
        }
        pending[pid] = .closing
        watch(pid: pid, timeout: 3)
    }

    private func watch(pid: pid_t, timeout: TimeInterval) {
        let started = Date()
        func check() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.pending[pid] == .closing else { return }
                    if !Proc.isAlive(pid) || NSRunningApplication(processIdentifier: pid)?.isTerminated == true {
                        self.pending[pid] = nil
                        self.refresh()
                    } else if Date().timeIntervalSince(started) > timeout {
                        self.pending[pid] = .didNotClose
                    } else {
                        check()
                    }
                }
            }
        }
        check()
    }

    // MARK: Inicialização

    func setLaunchItem(_ item: LaunchItem, enabled: Bool) {
        guard item.canToggle else { return }
        let domain = "gui/\(Proc.myUID)"
        if enabled {
            Shell.run("/bin/launchctl", ["enable", "\(domain)/\(item.label)"])
            let result = Shell.run("/bin/launchctl", ["bootstrap", domain, item.plistPath])
            Log.write("religar \(item.label): status \(result.status)")
        } else {
            guard confirm("Desligar \(item.label)?",
                          "Ele para agora e não abre mais com o Mac. Dá para religar aqui depois.", button: "Desligar") else { return }
            let result = Shell.run("/bin/launchctl", ["bootout", domain, item.plistPath])
            Shell.run("/bin/launchctl", ["disable", "\(domain)/\(item.label)"])
            Log.write("desligar \(item.label): status \(result.status)")
        }
        refresh()
    }

    // MARK: Utilidades

    func confirm(_ title: String, _ text: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancelar")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
