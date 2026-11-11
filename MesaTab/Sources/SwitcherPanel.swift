import AppKit

/// Painel flutuante com os cartões das janelas (ou apps) da mesa atual.
@MainActor
final class SwitcherPanel: NSPanel {
    let switcherView = SwitcherView()
    private let background = NSVisualEffectView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true

        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 20)
        contentView = background
        background.addSubview(switcherView)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(items: [SwitcherItem], selected: Int, previews: Bool, wideCards: Bool, maxColumns: Int) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let maxSize = NSSize(width: (screen.visibleFrame.width * 0.85).rounded(), height: (screen.visibleFrame.height * 0.85).rounded())
        switcherView.configure(items: items, selected: selected, previews: previews, wideCards: wideCards,
                               maxColumns: maxColumns, maxSize: maxSize)
        let size = switcherView.frame.size
        background.frame = NSRect(origin: .zero, size: size)
        switcherView.setFrameOrigin(.zero)
        let origin = NSPoint(x: (screen.visibleFrame.midX - size.width / 2).rounded(),
                             y: (screen.visibleFrame.midY - size.height / 2).rounded())
        setFrame(NSRect(origin: origin, size: size), display: true)
        invalidateShadow()
        orderFrontRegardless()
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

@MainActor
final class SwitcherView: NSView {
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var thumbnail: ((CGWindowID) -> CGImage?)?
    var selected = 0 { didSet { if oldValue != selected { needsDisplay = true } } }

    private var items: [SwitcherItem] = []
    private var cardFrames: [NSRect] = []
    private var previewHeight: CGFloat = 140
    private var usePreviews = false
    private var wideCards = false

    private let outer: CGFloat = 14
    private let spacing: CGFloat = 8
    private let pad: CGFloat = 8
    private let titleHeight: CGFloat = 20

    override var isFlipped: Bool { true }

    /// Colunas da grade atual (usado pelas setas ↑ ↓).
    private(set) var columns = 1

    /// Grade dinâmica: linhas equilibradas (5 = 3+2, 7 = 4+3, 9 = 3+3+3) e cartões do mesmo tamanho,
    /// maiores quando há poucas janelas e menores quando precisam caber na tela.
    func configure(items: [SwitcherItem], selected: Int, previews: Bool, wideCards: Bool, maxColumns: Int, maxSize: NSSize) {
        self.items = items
        self.selected = selected
        self.usePreviews = previews
        self.wideCards = wideCards

        let count = max(items.count, 1)
        let rows = Int((Double(count) / Double(max(maxColumns, 1))).rounded(.up))
        let columns = Int((Double(count) / Double(rows)).rounded(.up))
        self.columns = columns

        // Proporção e tamanho máximo da área de prévia de cada cartão.
        let aspect: CGFloat = previews ? 1.6 : (wideCards ? 1.5 : 1.0)
        let maxPreviewWidth: CGFloat = previews ? 340 : (wideCards ? 150 : 96)
        let cols = CGFloat(columns), rowCount = CGFloat(rows)
        let chrome = pad + 4 + titleHeight + pad * 0.5   // altura do cartão além da prévia

        var previewWidth = min(maxPreviewWidth, (maxSize.width - outer * 2 - (cols - 1) * spacing) / cols - pad * 2)
        let fitHeight = (maxSize.height - outer * 2 - (rowCount - 1) * spacing) / rowCount - chrome
        previewWidth = floor(max(min(previewWidth, fitHeight * aspect), 60))
        previewHeight = floor(previewWidth / aspect)

        let cardSize = NSSize(width: previewWidth + pad * 2, height: previewHeight + chrome)
        let contentWidth = cols * cardSize.width + (cols - 1) * spacing
        cardFrames = items.indices.map { index in
            let row = index / columns, column = index % columns
            let inRow = CGFloat(min(columns, items.count - row * columns))
            let rowWidth = inRow * cardSize.width + (inRow - 1) * spacing
            let x = outer + (contentWidth - rowWidth) / 2 + CGFloat(column) * (cardSize.width + spacing)
            let y = outer + CGFloat(row) * (cardSize.height + spacing)
            return NSRect(origin: NSPoint(x: x, y: y), size: cardSize)
        }
        setFrameSize(NSSize(width: contentWidth + outer * 2,
                            height: rowCount * cardSize.height + (rowCount - 1) * spacing + outer * 2))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, item) in items.enumerated() where cardFrames.indices.contains(index) {
            let card = cardFrames[index]
            if index == selected {
                NSColor.controlAccentColor.withAlphaComponent(0.30).setFill()
                NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12).fill()
            }

            let previewRect = NSRect(x: card.minX + pad, y: card.minY + pad, width: card.width - pad * 2, height: previewHeight)
            var drewPreview = false
            if usePreviews, let id = item.windowID, let image = thumbnail?(id) {
                let fit = aspectFit(CGSize(width: image.width, height: image.height), in: previewRect)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: fit, xRadius: 6, yRadius: 6).addClip()
                NSImage(cgImage: image, size: fit.size).draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1,
                                                             respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                NSGraphicsContext.restoreGraphicsState()
                drewPreview = true
            }
            if !drewPreview {
                if usePreviews {
                    NSColor.labelColor.withAlphaComponent(0.06).setFill()
                    NSBezierPath(roundedRect: previewRect, xRadius: 8, yRadius: 8).fill()
                }
                let side = min(previewRect.width, previewRect.height) * (usePreviews ? 0.5 : 1.0)
                let iconRect = NSRect(x: previewRect.midX - side / 2, y: previewRect.midY - side / 2, width: side, height: side)
                item.app.icon?.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }

            // Linha do título: ícone pequeno + nome da janela.
            let titleY = previewRect.maxY + 4
            var textX = card.minX + pad
            if usePreviews {
                let iconSize: CGFloat = 16
                item.app.icon?.draw(in: NSRect(x: textX, y: titleY + (titleHeight - iconSize) / 2, width: iconSize, height: iconSize),
                                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                textX += iconSize + 5
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            style.alignment = usePreviews ? .left : .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: index == selected ? .semibold : .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style,
            ]
            (item.title as NSString).draw(with: NSRect(x: textX, y: titleY + 2, width: card.maxX - pad - textX, height: titleHeight - 2),
                                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        }
    }

    private func aspectFit(_ size: CGSize, in rect: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return NSRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }

    private func index(at point: NSPoint) -> Int? {
        cardFrames.indices.first { cardFrames[$0].contains(point) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        if let index = index(at: convert(event.locationInWindow, from: nil)), index != selected { onHover?(index) }
    }

    override func mouseDown(with event: NSEvent) {
        if let index = index(at: convert(event.locationInWindow, from: nil)) { onClick?(index) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
