import AppKit

private enum KeyCode {
    static let tab: Int64 = 48
    static let escape: Int64 = 53
    static let returnKey: Int64 = 36
    static let keypadEnter: Int64 = 76
    static let left: Int64 = 123
    static let right: Int64 = 124
    static let down: Int64 = 125
    static let up: Int64 = 126
    static let q: Int64 = 12
    static let h: Int64 = 4
}

/// Escuta o teclado (precisa da permissão de Acessibilidade) e captura o ⌘+Tab.
@MainActor
final class KeyTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let switcher: Switcher

    init(switcher: Switcher) {
        self.switcher = switcher
    }

    func start() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: keyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    /// Religa a captura se o macOS a desligou. Retorna true se precisou religar.
    func ensureEnabled() -> Bool {
        guard let tap, !CGEvent.tapIsEnabled(tap: tap) else { return false }
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    /// Retorna true quando o evento deve ser engolido (não chega ao app em foco).
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false

        case .keyDown:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let command = flags.contains(.maskCommand)
            let shift = flags.contains(.maskShift)
            let otherModifiers = flags.contains(.maskControl) || flags.contains(.maskAlternate)

            if key == KeyCode.tab && command && !otherModifiers {
                if switcher.isActive {
                    switcher.step(shift ? -1 : 1)
                } else {
                    switcher.begin(reverse: shift)
                }
                return true
            }

            guard switcher.isActive else { return false }
            switch key {
            case KeyCode.escape: switcher.cancel()
            case KeyCode.left: switcher.step(-1)
            case KeyCode.right: switcher.step(1)
            case KeyCode.up: switcher.stepRow(-1)
            case KeyCode.down: switcher.stepRow(1)
            case KeyCode.returnKey, KeyCode.keypadEnter: switcher.confirm()
            case KeyCode.q: switcher.quitSelected()
            case KeyCode.h: switcher.hideSelected()
            default: break
            }
            return true

        case .keyUp:
            return switcher.isActive

        case .flagsChanged:
            if switcher.isActive && !event.flags.contains(.maskCommand) {
                switcher.confirm()
            }
            return false

        default:
            return false
        }
    }
}

private func keyTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let keyTap = Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue()
    let swallow = MainActor.assumeIsolated { keyTap.handle(type: type, event: event) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
