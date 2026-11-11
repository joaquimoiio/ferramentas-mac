import AppKit

/// Painel flutuante parecido com o ⌘+Tab do macOS: só ícones, nome do app selecionado embaixo.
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
        background.maskImage = Self.roundedMask(radius: 22)
        contentView = background
        background.addSubview(switcherView)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(apps: [NSRunningApplication], selected: Int) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        switcherView.configure(apps: apps, selected: selected, maxWidth: screen.visibleFrame.width - 80)
        let size = switcherView.frame.size
        background.frame = NSRect(origin: .zero, size: size)
        switcherView.setFrameOrigin(.zero)
        let origin = NSPoint(x: (screen.frame.midX - size.width / 2).rounded(),
                             y: (screen.frame.midY - size.height / 2).rounded())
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
    var selected = 0 { didSet { needsDisplay = true } }

    private var apps: [NSRunningApplication] = []
    private var iconSize: CGFloat = 96
    private let outer: CGFloat = 16
    private let cellPadding: CGFloat = 10
    private let spacing: CGFloat = 4
    private let labelHeight: CGFloat = 24
    private var cell: CGFloat { iconSize + cellPadding * 2 }

    func configure(apps: [NSRunningApplication], selected: Int, maxWidth: CGFloat) {
        self.apps = apps
        self.selected = selected
        let count = CGFloat(max(apps.count, 1))
        iconSize = 96
        let needed = count * cell + (count - 1) * spacing + outer * 2
        if needed > maxWidth {
            iconSize = max(28, floor((maxWidth - outer * 2 - (count - 1) * spacing) / count - cellPadding * 2))
        }
        setFrameSize(NSSize(width: count * cell + (count - 1) * spacing + outer * 2,
                            height: outer + cell + 4 + labelHeight + outer * 0.5))
        needsDisplay = true
    }

    private func cellRect(_ index: Int) -> NSRect {
        NSRect(x: outer + CGFloat(index) * (cell + spacing), y: outer * 0.5 + labelHeight + 4, width: cell, height: cell)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, app) in apps.enumerated() {
            let rect = cellRect(index)
            if index == selected {
                NSColor.labelColor.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
            }
            app.icon?.draw(in: rect.insetBy(dx: cellPadding, dy: cellPadding))
        }

        guard apps.indices.contains(selected) else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]
        let selectedRect = cellRect(selected)
        let width = min(max(cell * 2.2, 160), bounds.width - outer)
        let x = min(max(selectedRect.midX - width / 2, outer / 2), bounds.width - outer / 2 - width)
        let name = apps[selected].localizedName ?? ""
        (name as NSString).draw(with: NSRect(x: x, y: outer * 0.5, width: width, height: labelHeight),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: attributes)
    }

    private func index(at point: NSPoint) -> Int? {
        apps.indices.first { cellRect($0).contains(point) }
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
