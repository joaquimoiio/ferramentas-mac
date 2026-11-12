import AppKit
import Darwin

/// Um processo do usuário atual, como o kernel descreve.
struct ProcInfo {
    let pid: pid_t
    let ppid: pid_t
    /// Nome curto (até 16 letras), como no Monitor de Atividade.
    let comm: String
    let path: String
    let isZombie: Bool
    let start: Date?

    var name: String {
        let last = (path as NSString).lastPathComponent
        return last.isEmpty ? comm : last
    }
}

/// Leitura de processos com libproc/sysctl (sem permissões especiais).
enum Proc {
    static let myUID = getuid()
    static let myPID = getpid()

    /// Todos os processos do usuário atual (inclusive zumbis).
    static func userProcesses() -> [ProcInfo] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(myUID)]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        return procs.prefix(size / stride).compactMap { kp in
            let pid = kp.kp_proc.p_pid
            guard pid > 0 else { return nil }
            let comm = cString(kp.kp_proc.p_comm)
            let started = kp.kp_proc.p_un.__p_starttime
            let start = started.tv_sec > 0
                ? Date(timeIntervalSince1970: TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000)
                : nil
            return ProcInfo(pid: pid, ppid: kp.kp_eproc.e_ppid, comm: comm, path: path(of: pid),
                            isZombie: kp.kp_proc.p_stat == CChar(SZOMB), start: start)
        }
    }

    static func path(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        return String(cString: buffer)
    }

    /// Pasta em que o processo está rodando (a "pasta do projeto" de um servidor).
    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = cString(info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    /// Linha de comando completa (programa + argumentos).
    static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        var index = 4
        while index < size && buffer[index] != 0 { index += 1 }   // caminho do executável
        while index < size && buffer[index] == 0 { index += 1 }   // preenchimento
        var args: [String] = []
        while args.count < argc && index < size {
            let start = index
            while index < size && buffer[index] != 0 { index += 1 }
            args.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return args
    }

    struct Usage { let memory: UInt64; let cpuNanoseconds: UInt64 }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Memória real (a mesma coluna "Memória" do Monitor de Atividade) e tempo total de CPU.
    static func usage(of pid: pid_t) -> Usage? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        let ticks = info.ri_user_time + info.ri_system_time
        let nanoseconds = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
        return Usage(memory: info.ri_phys_footprint, cpuNanoseconds: nanoseconds)
    }

    static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Caminho do .app ao qual o executável pertence (o mais de fora), ou nil.
    /// Ferramentas de desenvolvedor não são "parte de um app": o Python do Xcode mora em
    /// "Xcode.app/Contents/Developer/.../Python3.framework/.../Python.app", e o das Command Line Tools em
    /// ".../Python3.framework/.../Python.app". Já os ajudantes do Chrome (dentro do framework do próprio Chrome) contam como Chrome.
    static func appBundle(containing path: String) -> String? {
        if path.contains(".app/Contents/Developer/") { return nil }
        guard let range = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        if path[..<range.lowerBound].contains(".framework/") { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// Memória em uso no Mac e memória total.
    static func systemMemory() -> (used: UInt64, total: UInt64) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(vm_kernel_page_size)
        // Mesma conta do Monitor de Atividade: memória de apps + fixa + comprimida.
        let app = UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count)
        let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (used, total)
    }

    static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let end = bytes.firstIndex(of: 0) ?? bytes.count
            return String(decoding: bytes[0..<end], as: UTF8.self)
        }
    }
}

/// Rodar um programa de linha de comando e ler a saída.
enum Shell {
    @discardableResult
    static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// Funções privadas do macOS, carregadas em tempo de execução (mesmo padrão do MesaTab).
enum PrivateAPI {
    private typealias MainConnectionIDFn = @convention(c) () -> Int32
    private typealias GetProcessForPIDFn = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> Int32
    private typealias IsAppUnresponsiveFn = @convention(c) (Int32, UnsafePointer<ProcessSerialNumber>) -> Bool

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

    private static let connection: Int32? = symbol(["SLSMainConnectionID", "CGSMainConnectionID"], as: MainConnectionIDFn.self).map { $0() }
    private static let getProcessForPID = symbol(["GetProcessForPID"], as: GetProcessForPIDFn.self)
    private static let isAppUnresponsive = symbol(["SLSEventIsAppUnresponsive", "CGSEventIsAppUnresponsive"], as: IsAppUnresponsiveFn.self)

    private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyWindowsWithOptionsAndTagsFn = @convention(c) (Int32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?
    private static let copyManagedDisplaySpaces = symbol(["SLSCopyManagedDisplaySpaces", "CGSCopyManagedDisplaySpaces"], as: CopyManagedDisplaySpacesFn.self)
    private static let copyWindowsWithOptionsAndTags = symbol(["SLSCopyWindowsWithOptionsAndTags", "CGSCopyWindowsWithOptionsAndTags"], as: CopyWindowsWithOptionsAndTagsFn.self)

    /// Janelas que pertencem a alguma mesa, de qualquer monitor.
    /// - opção 0x2: só as que estão mostradas na mesa (visíveis, mesmo que em outra mesa);
    /// - opção 0x7: também as minimizadas e as que o app "fechou" mas guardou (Electron, como o GitHub Desktop,
    ///   esconde a janela no X em vez de fechar). Para o servidor de janelas essas duas são idênticas (testado).
    /// Janelas "fantasmas" (ícone de arrastar, barras de 33 px) não pertencem a mesa nenhuma.
    static func windowsInAnySpace(options: UInt32) -> Set<CGWindowID>? {
        guard let connection, let copyManagedDisplaySpaces, let copyWindowsWithOptionsAndTags,
              let displays = copyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [NSDictionary] else { return nil }
        let spaces = displays.flatMap { (($0["Spaces"] as? [NSDictionary]) ?? []).compactMap { $0["id64"] as? UInt64 } }
        guard !spaces.isEmpty else { return nil }
        var setTags: UInt64 = 0
        var clearTags: UInt64 = 0
        let list = spaces.map { NSNumber(value: $0) } as CFArray
        guard let result = copyWindowsWithOptionsAndTags(connection, 0, list, options, &setTags, &clearTags)?
            .takeRetainedValue() as? [NSNumber] else { return nil }
        return Set(result.map { CGWindowID($0.uint32Value) })
    }

    static var canDetectUnresponsive: Bool { connection != nil && getProcessForPID != nil && isAppUnresponsive != nil }

    /// O app está com a "roda colorida" (o macOS marcou como sem resposta)? nil se não der para saber.
    static func isUnresponsive(_ pid: pid_t) -> Bool? {
        guard let connection, let getProcessForPID, let isAppUnresponsive else { return nil }
        var psn = ProcessSerialNumber()
        guard getProcessForPID(pid, &psn) == 0 else { return nil }
        return isAppUnresponsive(connection, &psn)
    }
}

/// Acessibilidade (opcional): única forma de saber se uma janela guardada está minimizada ou foi fechada no X.
enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Pede a permissão (mostra o aviso do macOS e abre os Ajustes).
    static func request() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Quantas janelas minimizadas o app tem. nil = sem permissão ou o app não respondeu.
    /// Janelas fechadas no X e guardadas pelo app não aparecem para a Acessibilidade.
    static func minimizedWindowCount(pid: pid_t) -> Int? {
        guard isTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows.filter { window in
            var minimized: CFTypeRef?
            return AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success
                && (minimized as? Bool) == true
        }.count
    }
}
