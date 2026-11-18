import AppKit
import Darwin

/// Funções privadas do macOS, carregadas em tempo de execução (as mesmas usadas por AltTab e yabai).
/// Se alguma não existir numa versão futura do macOS, o MesaTab cai num caminho público equivalente.
enum PrivateAPI {
    private typealias SetSymbolicHotKeyEnabledFn = @convention(c) (Int32, Bool) -> Int32
    private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> Int32
    private typealias SetFrontProcessFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> Int32
    private typealias PostEventRecordFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> Int32
    private typealias GetProcessForPIDFn = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> Int32

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)

    private static func symbol<T>(_ names: [String], as type: T.Type) -> T? {
        for name in names {
            if let pointer = dlsym(rtldDefault, name) ?? skyLight.flatMap({ dlsym($0, name) }) {
                return unsafeBitCast(pointer, to: type)
            }
        }
        return nil
    }

    private static let setSymbolicHotKeyEnabled = symbol(["SLSSetSymbolicHotKeyEnabled", "CGSSetSymbolicHotKeyEnabled"], as: SetSymbolicHotKeyEnabledFn.self)
    private static let axGetWindow = symbol(["_AXUIElementGetWindow"], as: AXGetWindowFn.self)
    private static let setFrontProcess = symbol(["_SLPSSetFrontProcessWithOptions"], as: SetFrontProcessFn.self)
    private static let postEventRecordTo = symbol(["SLPSPostEventRecordTo"], as: PostEventRecordFn.self)
    private static let getProcessForPIDFn = symbol(["GetProcessForPID"], as: GetProcessForPIDFn.self)

    // MARK: - Mesas (Spaces)

    private typealias MainConnectionIDFn = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyWindowsWithOptionsAndTagsFn = @convention(c) (Int32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?

    private static let connection: Int32? = symbol(["SLSMainConnectionID", "CGSMainConnectionID"], as: MainConnectionIDFn.self).map { $0() }
    private static let copyManagedDisplaySpaces = symbol(["SLSCopyManagedDisplaySpaces", "CGSCopyManagedDisplaySpaces"], as: CopyManagedDisplaySpacesFn.self)
    private static let copyWindowsWithOptionsAndTags = symbol(["SLSCopyWindowsWithOptionsAndTags", "CGSCopyWindowsWithOptionsAndTags"], as: CopyWindowsWithOptionsAndTagsFn.self)
    private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private static let copySpacesForWindows = symbol(["SLSCopySpacesForWindows", "CGSCopySpacesForWindows"], as: CopySpacesForWindowsFn.self)

    /// Mesas em que o servidor de janelas diz que a janela está (nil se não der para saber).
    static func spaceIDs(ofWindow windowID: CGWindowID) -> [UInt64]? {
        guard let connection, let copySpacesForWindows, windowID != 0 else { return nil }
        let windows = [NSNumber(value: windowID)] as CFArray
        return (copySpacesForWindows(connection, 0x7, windows)?.takeRetainedValue() as? [NSNumber])?.map(\.uint64Value)
    }

    /// Mesas por monitor, como o macOS descreve ("Current Space", "Spaces"…).
    static func managedDisplaySpaces() -> [NSDictionary]? {
        guard let connection, let copyManagedDisplaySpaces else { return nil }
        return copyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [NSDictionary]
    }

    /// IDs de todas as mesas, de todos os monitores.
    static func allSpaceIDs() -> [UInt64]? {
        guard let displays = managedDisplaySpaces() else { return nil }
        let ids = displays.flatMap { (($0["Spaces"] as? [NSDictionary]) ?? []).compactMap { $0["id64"] as? UInt64 } }
        return ids.isEmpty ? nil : ids
    }

    /// IDs das mesas que estão na frente agora (uma por monitor).
    static func visibleSpaceIDs() -> [UInt64]? {
        guard let displays = managedDisplaySpaces() else { return nil }
        let ids = displays.compactMap { ($0["Current Space"] as? NSDictionary)?["id64"] as? UInt64 }
        return ids.isEmpty ? nil : ids
    }

    /// Janelas que pertencem às mesas informadas (segundo o servidor de janelas, não pelo que aparece na tela).
    static func windowIDs(inSpaces spaces: [UInt64]) -> Set<CGWindowID>? {
        guard let connection, let copyWindowsWithOptionsAndTags, !spaces.isEmpty else { return nil }
        var setTags: UInt64 = 0
        var clearTags: UInt64 = 0
        let spaceList = spaces.map { NSNumber(value: $0) } as CFArray
        guard let result = copyWindowsWithOptionsAndTags(connection, 0, spaceList, 0x2, &setTags, &clearTags)?
            .takeRetainedValue() as? [NSNumber] else { return nil }
        return Set(result.map { CGWindowID($0.uint32Value) })
    }

    private typealias IsSymbolicHotKeyEnabledFn = @convention(c) (Int32) -> Bool
    private static let isSymbolicHotKeyEnabled = symbol(["SLSIsSymbolicHotKeyEnabled", "CGSIsSymbolicHotKeyEnabled"], as: IsSymbolicHotKeyEnabledFn.self)

    /// O ⌘+Tab original do macOS está ligado? (nil se não der para saber)
    static func isNativeCommandTabEnabled() -> Bool? {
        guard let isSymbolicHotKeyEnabled else { return nil }
        return isSymbolicHotKeyEnabled(1) || isSymbolicHotKeyEnabled(2)
    }

    /// Liga/desliga o ⌘+Tab e o ⌘+⇧+Tab originais do macOS (atalhos simbólicos 1 e 2).
    static func setNativeCommandTab(enabled: Bool) {
        guard let setSymbolicHotKeyEnabled else { return }
        _ = setSymbolicHotKeyEnabled(1, enabled)
        _ = setSymbolicHotKeyEnabled(2, enabled)
    }

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let axGetWindow else { return nil }
        var windowID: CGWindowID = 0
        return axGetWindow(element, &windowID) == 0 ? windowID : nil
    }

    static func processSerialNumber(for pid: pid_t) -> ProcessSerialNumber? {
        guard let getProcessForPIDFn else { return nil }
        var psn = ProcessSerialNumber()
        return getProcessForPIDFn(pid, &psn) == 0 ? psn : nil
    }

    /// Traz o processo para a frente focando uma janela específica, sem pular para outra mesa.
    static func bringToFront(_ psn: inout ProcessSerialNumber, windowID: CGWindowID) -> Bool {
        guard let setFrontProcess else { return false }
        let userGenerated: UInt32 = 0x200
        guard setFrontProcess(&psn, windowID, userGenerated) == 0 else { return false }
        makeKeyWindow(&psn, windowID: windowID)
        return true
    }

    private static func makeKeyWindow(_ psn: inout ProcessSerialNumber, windowID: CGWindowID) {
        guard let postEventRecordTo else { return }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: windowID) { raw in
            for (offset, byte) in raw.enumerated() { bytes[0x3c + offset] = byte }
        }
        for index in 0x20..<0x30 { bytes[index] = 0xff }
        bytes[0x08] = 0x01
        _ = postEventRecordTo(&psn, &bytes)
        bytes[0x08] = 0x02
        _ = postEventRecordTo(&psn, &bytes)
    }
}
