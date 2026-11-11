import AppKit

private let dockLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)

/// A barra do Dock da mesa (vidro do macOS 26 quando disponível).
@MainActor
final class DockPanel: NSPanel {
    let dockView = DockView()
    private let container: NSView

    init() {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 20
            glass.contentView = dockView
            container = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.maskImage = SwitcherPanel.roundedMask(radius: 18)
            effect.addSubview(dockView)
            container = effect
        }
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = dockLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        contentView = container
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Centraliza na parte de baixo da tela principal.
    func place(on screen: NSScreen) {
        let size = dockView.preferredSize
        let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.minY + 4,
                           width: size.width, height: size.height)
        setFrame(frame, display: true)
        container.frame = NSRect(origin: .zero, size: size)
        dockView.frame = NSRect(origin: .zero, size: size)
        invalidateShadow()
    }
}

/// Nome do app em cima do ícone ao passar o mouse.
@MainActor
final class DockTooltip: NSPanel {
    private let label = NSTextField(labelWithString: "")
    private let background = NSVisualEffectView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: dockLevel.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        background.material = .toolTip
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = SwitcherPanel.roundedMask(radius: 7)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        background.addSubview(label)
        contentView = background
    }

    func show(_ text: String, above rect: NSRect) {
        label.stringValue = text
        label.sizeToFit()
        let size = NSSize(width: ceil(label.frame.width) + 20, height: ceil(label.frame.height) + 8)
        background.frame = NSRect(origin: .zero, size: size)
        label.setFrameOrigin(NSPoint(x: 10, y: 4))
        setFrame(NSRect(x: (rect.midX - size.width / 2).rounded(), y: rect.maxY + 14, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
    }
}

@MainActor
final class DockView: NSView {
    var onClick: ((DockEntry) -> Void)?
    var onRightClick: ((DockEntry, NSEvent) -> Void)?
    /// Entrada sob o mouse (nil ao sair) e o retângulo do ícone na tela.
    var onHover: ((DockEntry?, NSRect) -> Void)?

    private(set) var preferredSize = NSSize(width: 100, height: 60)
    /// O que está desenhado agora, por seção (para diagnóstico).
    private(set) var summary = ""

    private var slots: [(entry: DockEntry, rect: NSRect)] = []
    private var separators: [CGFloat] = []
    private var iconSize: CGFloat = 48
    private var hovered: Int?
    private var pressed: Int?

    private let padX: CGFloat = 10
    private let padTop: CGFloat = 7
    private let dotArea: CGFloat = 10
    private let spacing: CGFloat = 4
    private let separatorMargin: CGFloat = 7

    func update(sections: [[DockEntry]], iconSize: CGFloat) {
        self.iconSize = iconSize
        slots = []
        separators = []
        var x = padX
        var first = true
        for section in sections where !section.isEmpty {
            if !first {
                x += separatorMargin
                separators.append(x)
                x += 1 + separatorMargin
            }
            first = false
            for (index, entry) in section.enumerated() {
                if index > 0 { x += spacing }
                slots.append((entry, NSRect(x: x, y: dotArea, width: iconSize, height: iconSize)))
                x += iconSize
            }
        }
        preferredSize = NSSize(width: max(x + padX, 60), height: dotArea + iconSize + padTop)
        summary = sections.filter { !$0.isEmpty }.map { $0.map(\.name).joined(separator: ", ") }.joined(separator: " | ")
        if let hovered, hovered >= slots.count { self.hovered = nil }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for x in separators {
            NSColor.labelColor.withAlphaComponent(0.2).setFill()
            NSRect(x: x, y: dotArea + 4, width: 1, height: iconSize - 8).fill()
        }

        for (index, slot) in slots.enumerated() {
            let entry = slot.entry
            var rect = slot.rect
            if index == hovered { rect = rect.offsetBy(dx: 0, dy: 2) }
            let alpha: CGFloat = index == pressed ? 0.6 : (entry.kind == .hidden ? 0.5 : 1)
            entry.icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)

            if entry.kind == .minimized { drawMinimizedMark(in: rect) }
            if let badge = entry.badge { drawBadge(badge, in: rect) }

            let dotAlpha: CGFloat
            switch entry.dot {
            case .here: dotAlpha = 0.85
            case .elsewhere: dotAlpha = 0.3
            case .none: dotAlpha = 0
            }
            if dotAlpha > 0 {
                NSColor.labelColor.withAlphaComponent(dotAlpha).setFill()
                NSBezierPath(ovalIn: NSRect(x: slot.rect.midX - 2, y: 3, width: 4, height: 4)).fill()
            }
        }
    }

    private func drawBadge(_ text: String, in rect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let shown = text.count > 3 ? "•" : text
        let textSize = (shown as NSString).size(withAttributes: attributes)
        let height: CGFloat = 17
        let width = max(height, textSize.width + 10)
        let badgeRect = NSRect(x: rect.maxX - width + 4, y: rect.maxY - height + 3, width: width, height: height)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: height / 2, yRadius: height / 2).fill()
        (shown as NSString).draw(at: NSPoint(x: badgeRect.midX - textSize.width / 2, y: badgeRect.midY - textSize.height / 2),
                                 withAttributes: attributes)
    }

    private func drawMinimizedMark(in rect: NSRect) {
        let size: CGFloat = 16
        let mark = NSRect(x: rect.maxX - size + 2, y: rect.minY - 2, width: size, height: size)
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(ovalIn: mark).fill()
        NSColor.labelColor.withAlphaComponent(0.75).setFill()
        NSRect(x: mark.midX - 4, y: mark.midY - 1, width: 8, height: 2).fill()
    }

    private func index(at point: NSPoint) -> Int? {
        slots.indices.first { slots[$0].rect.insetBy(dx: -spacing / 2, dy: -dotArea).contains(point) }
    }

    private func screenRect(of index: Int) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(slots[index].rect, to: nil))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let index = index(at: convert(event.locationInWindow, from: nil))
        guard index != hovered else { return }
        hovered = index
        needsDisplay = true
        if let index { onHover?(slots[index].entry, screenRect(of: index)) } else { onHover?(nil, .zero) }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        pressed = nil
        needsDisplay = true
        onHover?(nil, .zero)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = index(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let index = index(at: convert(event.locationInWindow, from: nil))
        defer { pressed = nil; needsDisplay = true }
        if let index, index == pressed { onClick?(slots[index].entry) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let index = index(at: convert(event.locationInWindow, from: nil)) {
            onRightClick?(slots[index].entry, event)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
