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
    static func directions() -> (CGKeyCode, CGKeyCode) {
        let left: CGKeyCode = 123, right: CGKeyCode = 124
        guard let (all, current) = mainDisplaySpaces(), let index = all.firstIndex(of: current) else { return (right, left) }
        return index == all.count - 1 ? (left, right) : (right, left)
    }

    /// Simula Ctrl+seta como um teclado de verdade: aperta Ctrl, aperta/solta a seta, solta Ctrl.
    static func press(_ key: CGKeyCode) {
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

import ScreenCaptureKit

/// Autoteste do Dock da mesa:
///  1) abre a Calculadora, fecha, e compara o que o Dock desenha com o que deveria mostrar;
///  2) abre o Mission Control, registra eventos, camadas das janelas e tira uma foto da tela.
@MainActor
final class DockSelfTest {
    nonisolated static let notification = Notification.Name("com.joaquimoiio.MesaTab.selftest.dock")
    nonisolated static let report = Diagnostics.directory.appendingPathComponent("dock-selftest.txt")
    nonisolated static let screenshot = Diagnostics.directory.appendingPathComponent("mission-control.png")

    private let dock: DockController
    private let missionControl: MissionControlObserver
    private var lines: [String] = []
    private let start = Diagnostics.now()
    private var previousApp: NSRunningApplication?

    init(dock: DockController, missionControl: MissionControlObserver) {
        self.dock = dock
        self.missionControl = missionControl
    }

    func run() {
        previousApp = NSWorkspace.shared.frontmostApplication
        dock.debugShow()
        note("inicial: \(dock.debugState())")
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        NSWorkspace.shared.openApplication(at: calculator, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)

        at(1.5) { self.note("calculadora aberta: \(self.dock.debugState())") }
        at(1.6) {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").forEach { $0.terminate() }
            self.note("── fechando a calculadora")
        }
        at(1.9) { self.note("0,3 s depois: \(self.dock.debugState())") }
        at(2.8) { self.note("1,2 s depois: \(self.dock.debugState())") }

        at(3.2) {
            self.note("── abrindo o Mission Control")
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                               configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
        at(4.6) {
            self.note("no Mission Control: observador ativo=\(self.missionControl.isActive)")
            self.note("painel do Dock da mesa: \(self.dock.debugPanelInfo)")
            self.note("janelas na tela (dono / camada / tamanho):\n" + Self.windowLayers())
            Self.captureScreen()
        }
        at(5.6) {
            self.note("── saindo do Mission Control (Esc)")
            Self.pressEscape()
        }
        at(6.8) {
            self.dock.debugHold = false
            self.note("depois do Mission Control: observador ativo=\(self.missionControl.isActive) \(self.dock.debugPanelInfo)")
            if let previous = self.previousApp, let url = previous.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
            try? FileManager.default.createDirectory(at: Diagnostics.directory, withIntermediateDirectories: true)
            try? self.lines.joined(separator: "\n").write(to: Self.report, atomically: true, encoding: .utf8)
        }
    }

    private func at(_ seconds: Double, _ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { block() } }
    }

    private func note(_ text: String) {
        lines.append("\(Diagnostics.ms(since: start)) ms  \(text)")
    }

    private static func windowLayers() -> String {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return "?" }
        let own = ProcessInfo.processInfo.processIdentifier
        return info.prefix(40).compactMap { window -> String? in
            let owner = window[kCGWindowOwnerName as String] as? String ?? "?"
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            let pid = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard layer != 0 || owner == "Dock" else { return nil }
            let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            return "    \(pid == own ? "MesaTab" : owner) / \(layer) / \(Int(bounds.width))x\(Int(bounds.height)) em (\(Int(bounds.minX)),\(Int(bounds.minY)))"
        }.joined(separator: "\n")
    }

    private static func pressEscape() {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
        }
    }

    private static func captureScreen() {
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let image: CGImage?
            if #available(macOS 26.0, *) {
                let config = SCScreenshotConfiguration()
                config.width = display.width
                config.height = display.height
                config.dynamicRange = .sdr
                image = await withCheckedContinuation { continuation in
                    SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config) { output, _ in
                        continuation.resume(returning: output?.sdrImage)
                    }
                }
            } else {
                let config = SCStreamConfiguration()
                config.width = display.width
                config.height = display.height
                image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            }
            guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            try? png.write(to: screenshot)
        }
    }
}

/// Filma a faixa de baixo da tela (onde ficam os Docks) enquanto o Mission Control abre e fecha.
/// Junta os quadros numa imagem só (um embaixo do outro, com o tempo em ms) em mission-control-frames.png.
@MainActor
final class MissionControlFilm {
    nonisolated static let notification = Notification.Name("com.joaquimoiio.MesaTab.selftest.film")
    nonisolated static let output = Diagnostics.directory.appendingPathComponent("mission-control-frames.png")

    var switchDeskInside = false
    var dockState: (() -> String)?

    func run() {
        let (go, back) = SpaceSwitchSelfTest.directions()
        var log: [String] = []
        Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let start = Diagnostics.now()
            var frames: [(String, CGImage)] = []
            var opened = false, closed = false, switched = false, returned = false
            let total = switchDeskInside ? 4.4 : 2.6
            let escapeAt = switchDeskInside ? 3300.0 : 1500.0
            while Double(Diagnostics.now() - start) / 1e9 < total {
                let elapsed = Double(Diagnostics.now() - start) / 1e6
                if switchDeskInside && !switched && elapsed > 1100 {
                    switched = true
                    log.append("── \(Int(elapsed)) ms trocando de mesa dentro do Mission Control")
                    SpaceSwitchSelfTest.press(go)
                }
                if switchDeskInside && !returned && elapsed > 2300 {
                    returned = true
                    log.append("── \(Int(elapsed)) ms voltando de mesa dentro do Mission Control")
                    SpaceSwitchSelfTest.press(back)
                }
                if let dockState, switchDeskInside {
                    let mesa = PrivateAPI.visibleSpaceIDs()?.map(String.init).joined(separator: ",") ?? "?"
                    let line = "mesa=\(mesa) \(dockState())"
                    if log.last.map({ !$0.hasSuffix(line) }) ?? true { log.append("\(Int(elapsed)) ms \(line)") }
                }
                if !opened && elapsed > 150 {
                    opened = true
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                                       configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
                }
                if !closed && elapsed > escapeAt {
                    closed = true
                    let source = CGEventSource(stateID: .hidSystemState)
                    for down in [true, false] { CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
                }
                if let image = await Self.capture(filter, display) {
                    let mc = MissionControlObserver.isMissionControlOnScreen() ? " MC" : ""
                    frames.append((String(format: "%.0f ms%@", Double(Diagnostics.now() - start) / 1e6, mc), image))
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            Self.writeStrip(frames)
            try? log.joined(separator: "\n").write(to: Diagnostics.directory.appendingPathComponent("mission-control-desk.txt"), atomically: true, encoding: .utf8)
        }
    }

    private static func capture(_ filter: SCContentFilter, _ display: SCDisplay) async -> CGImage? {
        guard #available(macOS 26.0, *) else { return nil }
        let config = SCScreenshotConfiguration()
        config.width = display.width
        config.height = display.height
        config.dynamicRange = .sdr
        return await withCheckedContinuation { continuation in
            SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config) { output, _ in
                continuation.resume(returning: output?.sdrImage)
            }
        }
    }

    /// Recorta os 130 px de baixo de cada quadro e empilha.
    private static func writeStrip(_ frames: [(String, CGImage)]) {
        guard let first = frames.first?.1 else { return }
        let width = first.width, strip = 130 * first.height / 956, label = 22
        let height = frames.count * (strip + label)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 0.15, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (index, (text, image)) in frames.enumerated() {
            let top = height - index * (strip + label)
            if let cropped = image.cropping(to: CGRect(x: 0, y: image.height - strip, width: image.width, height: strip)) {
                context.draw(cropped, in: CGRect(x: 0, y: top - label - strip, width: width, height: strip))
            }
            (text as NSString).draw(at: NSPoint(x: 8, y: top - label + 3),
                                    withAttributes: [.font: NSFont.boldSystemFont(ofSize: 16), .foregroundColor: NSColor.yellow])
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage(), let png = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: output)
    }
}
