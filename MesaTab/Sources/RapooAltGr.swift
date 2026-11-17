import Foundation
import IOKit

/// Teclado Rapoo E9050L (USB 24ae:1008): a tecla "Alt Gr / cmd" manda Command direito, então ⌘dir+W fechava
/// a janela em vez de dar "?". Enquanto o MesaTab está aberto, ela vira Option direito (o AltGr do layout ABNT:
/// ⌘dir+W = ?, ⌘dir+Q = /). A troca é feita pelo próprio macOS (`hidutil`), só neste teclado.
enum RapooKeyboard {
    static let matching = #"{"VendorID":0x24ae,"ProductID":0x1008}"#
    static let vendorID = 0x24ae
    static let productID = 0x1008
    // 0x7000000E7 = Command direito → 0x7000000E6 = Option direito
    private static let remap = #"{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x7000000E7,"HIDKeyboardModifierMappingDst":0x7000000E6}]}"#
    private static let none = #"{"UserKeyMapping":[]}"#

    /// Liga ou desliga a troca. Retorna o código de saída do hidutil (0 = ok; sem o teclado conectado também é 0).
    @discardableResult
    static func set(_ enabled: Bool) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = ["property", "--matching", matching, "--set", enabled ? remap : none]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}

/// Mantém a troca ligada: aplica ao abrir e de novo sempre que o teclado (re)conecta
/// (o macOS esquece a troca quando o receptor USB é desconectado).
@MainActor
final class RapooAltGr {
    private let queue = DispatchQueue(label: "com.joaquimoiio.MesaTab.altgr")
    private var port: IONotificationPortRef?
    private var iterator: io_iterator_t = 0
    /// Muda a cada start/stop, para descartar reaplicações agendadas antes de desligar.
    private var generation = 0

    var isRunning: Bool { port != nil }

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        generation += 1
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)

        let matching = IOServiceMatching("IOHIDEventService") as NSMutableDictionary
        matching["IOPropertyMatch"] = ["VendorID": RapooKeyboard.vendorID, "ProductID": RapooKeyboard.productID]
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            var connected = false
            var service = IOIteratorNext(iterator)
            while service != 0 {
                connected = true
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard connected else { return }
            let owner = Unmanaged<RapooAltGr>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { owner.scheduleApply(reason: "teclado conectado") }
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let result = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matching as CFDictionary, callback, refcon, &iterator)
        if result == KERN_SUCCESS {
            // Arma a notificação e já trata o teclado se ele estiver conectado.
            callback(refcon, iterator)
        } else {
            Diagnostics.log("altgr: falha ao vigiar o teclado Rapoo (\(result))")
        }
    }

    /// Desliga a troca e devolve o ⌘ direito. `waitUntilDone` para usar ao fechar o app.
    func stop(waitUntilDone: Bool = false) {
        guard let port else { return }
        generation += 1
        if iterator != 0 { IOObjectRelease(iterator) }
        iterator = 0
        IONotificationPortDestroy(port)
        self.port = nil
        let work: @Sendable () -> Void = {
            let status = RapooKeyboard.set(false)
            if status != 0 { DispatchQueue.main.async { Diagnostics.log("altgr: erro ao desligar (hidutil status=\(status))") } }
        }
        if waitUntilDone { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// O teclado aparece no kernel um pouco antes de o sistema de eventos registrá-lo,
    /// então aplica algumas vezes depois de cada conexão (a mesma troca repetida não muda nada).
    private func scheduleApply(reason: String) {
        let current = generation
        for delay in [0.0, 0.5, 2.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.queue.async {
                        let status = RapooKeyboard.set(true)
                        guard delay == 0 || status != 0 else { return }
                        DispatchQueue.main.async { Diagnostics.log("altgr: ⌘ direito do Rapoo → AltGr (\(reason)) status=\(status)") }
                    }
                }
            }
        }
    }
}
