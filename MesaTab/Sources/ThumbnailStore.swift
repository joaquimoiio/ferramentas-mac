import AppKit
import ScreenCaptureKit

/// Prévias das janelas da mesa atual. Só funciona com a permissão de Gravação de Tela.
/// As imagens ficam só na memória do MesaTab: nada é salvo em disco nem enviado para fora.
@MainActor
final class ThumbnailStore {
    private(set) var images: [CGWindowID: CGImage] = [:]
    var onUpdate: (() -> Void)?
    private var task: Task<Void, Never>?

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Atualiza as prévias, uma de cada vez (sem rajadas), na ordem pedida.
    /// Quem chama já conferiu a permissão de Gravação de Tela.
    func refresh(_ windowIDs: [CGWindowID]) {
        task?.cancel()
        let wanted = Set(windowIDs)
        images = images.filter { wanted.contains($0.key) }
        guard !windowIDs.isEmpty else { return }
        let ids = Array(windowIDs.prefix(24))

        task = Task { [weak self] in
            let start = Diagnostics.now()
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let listTime = Diagnostics.ms(since: start)
            var byID: [CGWindowID: SCWindow] = [:]
            for window in content.windows { byID[window.windowID] = window }
            var captured = 0
            var firstTime = ""
            for id in ids {
                if Task.isCancelled { return }
                guard let window = byID[id], let image = await ThumbnailCapture.capture(window) else { continue }
                captured += 1
                if firstTime.isEmpty { firstTime = Diagnostics.ms(since: start) }
                self?.images[id] = image
                self?.onUpdate?()
            }
            Diagnostics.log("prévias: lista=\(listTime)ms primeira=\(firstTime)ms todas(\(captured))=\(Diagnostics.ms(since: start))ms")
        }
    }
}

enum ThumbnailCapture {
    private static let maxPixelHeight: CGFloat = 480

    static func capture(_ window: SCWindow) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let factor = min(1, maxPixelHeight / max(1, window.frame.height * scale))
        let width = max(1, Int(window.frame.width * scale * factor))
        let height = max(1, Int(window.frame.height * scale * factor))

        if #available(macOS 26.0, *) {
            // No macOS 26 a captura de imagem única evita abrir um stream por janela.
            let config = SCScreenshotConfiguration()
            config.width = width
            config.height = height
            config.showsCursor = false
            config.dynamicRange = .sdr
            return await withCheckedContinuation { continuation in
                SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config) { output, _ in
                    continuation.resume(returning: output?.sdrImage)
                }
            }
        } else {
            let config = SCStreamConfiguration()
            config.width = width
            config.height = height
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
    }
}
