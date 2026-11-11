import AppKit

/// Medições de desempenho e autoteste da troca de mesa.
/// Logs em ~/Library/Logs/MesaTab/ (perf.log e selftest.txt). Nada sai do computador.
enum Diagnostics {
    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MesaTab")
    static let perfLog = directory.appendingPathComponent("perf.log")
    static let selfTestReport = directory.appendingPathComponent("selftest.txt")
    static let selfTestNotification = Notification.Name("com.joaquimoiio.MesaTab.selftest")

    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    static func ms(since start: UInt64) -> String {
        String(format: "%.1f", Double(now() - start) / 1_000_000)
    }

    /// Acrescenta uma linha ao perf.log (fica limitado a ~512 KB).
    static func log(_ line: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let text = "\(formatter.string(from: Date())) \(line)\n"
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let size = try? FileManager.default.attributesOfItem(atPath: perfLog.path)[.size] as? Int, size > 512_000 {
            try? FileManager.default.removeItem(at: perfLog)
        }
        if let handle = try? FileHandle(forWritingTo: perfLog) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: perfLog)
        }
    }

    static func appNames(_ windows: [WindowInfo]) -> String {
        var seen: [String] = []
        for window in windows {
            if let name = NSRunningApplication(processIdentifier: window.pid)?.localizedName, !seen.contains(name) { seen.append(name) }
        }
        return seen.joined(separator: ", ")
    }
}

/// Troca para a mesa vizinha e volta (Ctrl+← / Ctrl+→), registrando a cada 15 ms o que o
/// método antigo ("janelas na tela") e o novo ("janelas da mesa") enxergam durante a animação.
@MainActor
final class SpaceSwitchSelfTest {
    private var samples: [String] = []
    private var timer: Timer?
    private var start: UInt64 = 0
    private var last = ""

    func run() {
        let (direction, back) = Self.directions()
        samples = ["Autoteste de troca de mesa — \(Date())", "mesas: \(Self.spaceOrder())", ""]
        start = Diagnostics.now()
        timer = Timer.scheduledTimer(withTimeInterval: 0.015, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated { self?.mark("→ trocando de mesa"); Self.press(direction) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            MainActor.assumeIsolated { self?.mark("← voltando"); Self.press(back) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.6) { [weak self] in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    private func mark(_ text: String) {
        samples.append("\(Diagnostics.ms(since: start)) ms  ── \(text)")
    }

    private func sample() {
        let spaces = PrivateAPI.visibleSpaceIDs()?.map(String.init).joined(separator: ",") ?? "?"
        let old = Diagnostics.appNames(WindowLister.windowsOnCurrentSpace(filterBySpace: false))
        let new = Diagnostics.appNames(WindowLister.windowsOnCurrentSpace())
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let line = "mesa=\(spaces) foco=\(front) | antigo: [\(old)] | novo: [\(new)]"
        guard line != last else { return }
        last = line
        samples.append("\(Diagnostics.ms(since: start)) ms  \(line)")
    }

    private func finish() {
        timer?.invalidate()
        try? FileManager.default.createDirectory(at: Diagnostics.directory, withIntermediateDirectories: true)
        try? samples.joined(separator: "\n").write(to: Diagnostics.selfTestReport, atomically: true, encoding: .utf8)
    }

    /// Ordem das mesas do monitor principal e a posição da atual.
    private static func spaceOrder() -> String {
        guard let (all, current) = mainDisplaySpaces() else { return "?" }
        return all.map { $0 == current ? "[\($0)]" : "\($0)" }.joined(separator: " ")
    }

    private static func mainDisplaySpaces() -> ([UInt64], UInt64)? {
        guard let list = PrivateAPI.managedDisplaySpaces()?.first,
              let spaces = list["Spaces"] as? [NSDictionary],
              let current = (list["Current Space"] as? NSDictionary)?["id64"] as? UInt64 else { return nil }
        return (spaces.compactMap { $0["id64"] as? UInt64 }, current)
    }

    /// Se estiver na última mesa, vai para a esquerda e volta; senão, direita e volta.
    private static func directions() -> (CGKeyCode, CGKeyCode) {
        let left: CGKeyCode = 123, right: CGKeyCode = 124
        guard let (all, current) = mainDisplaySpaces(), let index = all.firstIndex(of: current) else { return (right, left) }
        return index == all.count - 1 ? (left, right) : (right, left)
    }

    /// Simula Ctrl+seta como um teclado de verdade: aperta Ctrl, aperta/solta a seta, solta Ctrl.
    private static func press(_ key: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        let control: CGKeyCode = 59
        let sequence: [(CGKeyCode, Bool, CGEventFlags)] = [
            (control, true, [.maskControl]),
            (key, true, [.maskControl, .maskSecondaryFn, .maskNumericPad]),
            (key, false, [.maskControl, .maskSecondaryFn, .maskNumericPad]),
            (control, false, []),
        ]
        for (code, down, flags) in sequence {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            usleep(8_000)
        }
    }
}

/// Simula dois ⌘+Tab (vai para a janela anterior e volta) para medir o caminho completo:
/// teclado → lista → painel → prévias → foco. Os tempos ficam no perf.log.
@MainActor
enum CommandTabSelfTest {
    nonisolated static let notification = Notification.Name("com.joaquimoiio.MesaTab.selftest.tab")

    static func run() {
        Diagnostics.log("── autoteste ⌘+Tab: início")
        commandTab(hold: 0.45)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated { commandTab(hold: 0.45) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            MainActor.assumeIsolated { Diagnostics.log("── autoteste ⌘+Tab: fim") }
        }
    }

    /// Segura ⌘, aperta Tab, espera `hold` segundos (o painel aparece) e solta ⌘.
    private static func commandTab(hold: TimeInterval) {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ key: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
        let command: CGKeyCode = 55, tab: CGKeyCode = 48
        post(command, true, [.maskCommand])
        post(tab, true, [.maskCommand])
        post(tab, false, [.maskCommand])
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
            post(command, false, [])
        }
    }
}
