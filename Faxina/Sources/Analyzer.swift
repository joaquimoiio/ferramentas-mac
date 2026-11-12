import AppKit

// MARK: - Modelos

struct IdleApp: Identifiable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let bundleID: String?
    let path: String
    let launchDate: Date?
    let memory: UInt64
    /// Tem janela guardada fora da tela que pode ser minimizada (sem Acessibilidade não dá para ter certeza).
    let maybeMinimized: Bool
}

struct Server: Identifiable {
    var id: String { "\(pid):\(port)" }
    let pid: pid_t
    let port: Int
    /// Endereço em que escuta ("*" = qualquer um, "127.0.0.1"…).
    let address: String
    let name: String
    let command: String
    let path: String
    let folder: String?
    let start: Date?
    let appPath: String?
}

struct StuckItem: Identifiable {
    enum Kind { case unresponsive, zombie, orphan }
    var id: String { "\(kind)-\(pid)" }
    let kind: Kind
    let pid: pid_t
    let name: String
    let path: String
    let detail: String
    let start: Date?
    /// Para zumbis: quem precisa fechar para ele sumir.
    let parentPID: pid_t?
    let parentName: String?
}

struct UsageGroup: Identifiable {
    var id: String { key }
    let key: String
    let name: String
    /// Caminho do .app ou do executável (para o ícone).
    let path: String
    let bundleID: String?
    let isApp: Bool
    let pids: [pid_t]
    let memory: UInt64
    /// Em % de um núcleo (100 = um núcleo inteiro).
    let cpu: Double
}

struct LaunchItem: Identifiable {
    enum Scope: String { case user = "Seu usuário", global = "Todos os usuários", daemon = "Sistema (daemon)" }
    var id: String { plistPath }
    let label: String
    let plistPath: String
    let program: String?
    let scope: Scope
    let isLoaded: Bool
    let runningPID: pid_t?
    let isDisabled: Bool
    let isBroken: Bool
    let runAtLoad: Bool
    let keepAlive: Bool

    var canToggle: Bool { scope == .user }
}

struct Snapshot {
    var idle: [IdleApp] = []
    var servers: [Server] = []
    var stuck: [StuckItem] = []
    var usage: [UsageGroup] = []
    var launchItems: [LaunchItem] = []
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = 0
    var unresponsiveSupported = true
    var duration: TimeInterval = 0
}

// MARK: - Proteção

enum Safety {
    /// Pastas de programas do macOS: nunca aparecem nas listas de processos.
    static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/Library/Developer/CommandLineTools/usr/libexec/"]
    static let ownBundles: Set<String> = ["com.joaquimoiio.Faxina", "com.joaquimoiio.MesaTab"]

    static func isSystem(path: String) -> Bool {
        path.isEmpty || systemPrefixes.contains { path.hasPrefix($0) }
    }

    static func isOwn(pid: pid_t, path: String) -> Bool {
        if pid == Proc.myPID { return true }
        if let app = Proc.appBundle(containing: path), let id = Bundle(path: app)?.bundleIdentifier { return ownBundles.contains(id) }
        return false
    }
}

// MARK: - Varredura

/// Guarda a leitura anterior de CPU para calcular o uso entre duas varreduras.
final class CPUSampler: @unchecked Sendable {
    private var previous: [pid_t: (ns: UInt64, at: TimeInterval)] = [:]

    func percent(pid: pid_t, nanoseconds: UInt64, now: TimeInterval) -> Double {
        defer { previous[pid] = (nanoseconds, now) }
        guard let last = previous[pid], now > last.at, nanoseconds >= last.ns else { return 0 }
        return Double(nanoseconds - last.ns) / ((now - last.at) * 1_000_000_000) * 100
    }

    func forget(except alive: Set<pid_t>) {
        previous = previous.filter { alive.contains($0.key) }
    }
}

enum Analyzer {
    static let devTools: Set<String> = [
        "node", "python", "python3", "Python", "ruby", "java", "deno", "bun", "esbuild", "vite", "php",
        "npm", "npx", "yarn", "pnpm", "next-server", "webpack", "tsc", "tsserver", "uvicorn", "gunicorn",
        "puma", "rails", "flask", "go", "cargo", "dotnet", "beam.smp", "watchman", "turbo", "nodemon",
    ]

    static func scan(sampler: CPUSampler) -> Snapshot {
        let started = Date()
        var snapshot = Snapshot()
        let processes = Proc.userProcesses()
        let visible = processes.filter { !Safety.isSystem(path: $0.path) && !Safety.isOwn(pid: $0.pid, path: $0.path) }
        let now = ProcessInfo.processInfo.systemUptime

        // Caminho oficial de cada app aberto (o Chrome, por exemplo, roda de uma cópia temporária "code_sign_clone").
        var bundleByPID: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let url = app.bundleURL, url.pathExtension == "app" { bundleByPID[app.processIdentifier] = url.path }
        }

        // Uso de memória/CPU, agrupando os ajudantes no app dono.
        var groups: [String: (name: String, path: String, isApp: Bool, pids: [pid_t], memory: UInt64, cpu: Double)] = [:]
        for proc in visible where !proc.isZombie {
            guard let usage = Proc.usage(of: proc.pid) else { continue }
            let cpu = sampler.percent(pid: proc.pid, nanoseconds: usage.cpuNanoseconds, now: now)
            let app = bundleByPID[proc.pid] ?? Proc.appBundle(containing: proc.path)
            let key = app ?? "pid:\(proc.pid)"
            var group = groups[key] ?? (app.map(appName) ?? displayName(proc), app ?? proc.path, app != nil, [], 0, 0)
            group.pids.append(proc.pid)
            group.memory += usage.memory
            group.cpu += cpu
            groups[key] = group
        }
        sampler.forget(except: Set(visible.map(\.pid)))
        snapshot.usage = groups.map { key, group in
            UsageGroup(key: key, name: group.name, path: group.path,
                       bundleID: group.isApp ? Bundle(path: group.path)?.bundleIdentifier : nil,
                       isApp: group.isApp, pids: group.pids, memory: group.memory, cpu: group.cpu)
        }
        let memoryByApp = Dictionary(groups.filter { $0.value.isApp }.map { ($0.key, $0.value.memory) }, uniquingKeysWith: +)

        // Apps abertos sem nenhuma janela.
        let startByPID = Dictionary(processes.compactMap { p in p.start.map { (p.pid, $0) } }, uniquingKeysWith: { a, _ in a })
        let windows = pidsWithWindows()
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != Proc.myPID
        }
        snapshot.idle = apps.compactMap { app in
            let pid = app.processIdentifier
            guard !windows.visible.contains(pid), !app.isHidden,
                  app.bundleIdentifier != "com.apple.finder",
                  !Safety.ownBundles.contains(app.bundleIdentifier ?? "") else { return nil }
            // Janela guardada fora da tela: minimizada (fica fora da lista) ou fechada no X (entra).
            var maybeMinimized = false
            if windows.stored.contains(pid) {
                switch Accessibility.minimizedWindowCount(pid: pid) {
                case .some(let count) where count > 0: return nil
                case .some: break
                case .none: maybeMinimized = true
                }
            }
            let path = app.bundleURL?.path ?? ""
            return IdleApp(pid: pid, name: app.localizedName ?? (path as NSString).lastPathComponent,
                           bundleID: app.bundleIdentifier, path: path, launchDate: app.launchDate ?? startByPID[app.processIdentifier],
                           memory: memoryByApp[path] ?? Proc.usage(of: pid)?.memory ?? 0, maybeMinimized: maybeMinimized)
        }.sorted { $0.memory > $1.memory }

        // Servidores escutando em portas.
        snapshot.servers = listeningServers(processes: Dictionary(visible.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }))
        let serverPIDs = Set(snapshot.servers.map(\.pid))

        // Travados, zumbis e órfãos.
        var stuck: [StuckItem] = []
        snapshot.unresponsiveSupported = PrivateAPI.canDetectUnresponsive
        for app in apps where PrivateAPI.isUnresponsive(app.processIdentifier) == true {
            stuck.append(StuckItem(kind: .unresponsive, pid: app.processIdentifier, name: app.localizedName ?? "",
                                   path: app.bundleURL?.path ?? "", detail: "Não está respondendo (roda colorida).",
                                   start: app.launchDate, parentPID: nil, parentName: nil))
        }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        for proc in processes where proc.isZombie {
            let parent = byPID[proc.ppid]
            stuck.append(StuckItem(kind: .zombie, pid: proc.pid, name: proc.comm, path: proc.path,
                                   detail: "Processo zumbi: já terminou, mas o processo pai não recolheu.",
                                   start: proc.start, parentPID: proc.ppid, parentName: parent?.name))
        }
        for proc in visible where !proc.isZombie && proc.ppid == 1 && !serverPIDs.contains(proc.pid)
            && Proc.appBundle(containing: proc.path) == nil && devTools.contains(proc.name) {
            let args = Proc.arguments(of: proc.pid).dropFirst().joined(separator: " ")
            stuck.append(StuckItem(kind: .orphan, pid: proc.pid, name: proc.name, path: proc.path,
                                   detail: "Ficou rodando sozinho (o terminal ou app que abriu já fechou). " + String(args.prefix(160)),
                                   start: proc.start, parentPID: nil, parentName: nil))
        }
        snapshot.stuck = stuck

        snapshot.launchItems = launchItems()
        (snapshot.memoryUsed, snapshot.memoryTotal) = Proc.systemMemory()
        snapshot.duration = Date().timeIntervalSince(started)
        return snapshot
    }

    /// Nome de um processo solto: o do executável, ou o argv[0] quando o executável tem nome de versão
    /// (o Claude Code roda como ".../versions/2.1.322", mas se apresenta como "claude").
    static func displayName(_ proc: ProcInfo) -> String {
        guard proc.name.first?.isNumber == true else { return proc.name }
        let argv0 = (Proc.arguments(of: proc.pid).first.map { ($0 as NSString).lastPathComponent }) ?? ""
        return argv0.isEmpty || argv0 == proc.name ? proc.comm : argv0
    }

    static func appName(_ path: String) -> String {
        let bundle = Bundle(path: path)
        let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        return name ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Apps com janela de verdade: `visible` = mostrada em alguma mesa; `stored` = guardada fora da tela
    /// (minimizada ou fechada no X mas mantida pelo app). Sem a informação das mesas, vale só o que está na tela.
    static func pidsWithWindows() -> (visible: Set<pid_t>, stored: Set<pid_t>) {
        let shown = PrivateAPI.windowsInAnySpace(options: 0x2)
        let all = PrivateAPI.windowsInAnySpace(options: 0x7)
        let options: CGWindowListOption = shown == nil ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return ([], []) }
        var visible = Set<pid_t>()
        var stored = Set<pid_t>()
        for window in info {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 60, bounds.height >= 40 else { continue }
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            if let shown {
                if shown.contains(id) { visible.insert(pid) } else if all?.contains(id) == true { stored.insert(pid) }
            } else {
                visible.insert(pid)
            }
        }
        return (visible, stored)
    }

    // MARK: Servidores

    static func listeningServers(processes: [pid_t: ProcInfo]) -> [Server] {
        let output = Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-a", "-u", "\(Proc.myUID)", "-Fpn"]).output
        var seen = Set<String>()
        var servers: [Server] = []
        var pid: pid_t = 0
        for line in output.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            if tag == "p" { pid = pid_t(value) ?? 0; continue }
            guard tag == "n", let proc = processes[pid],
                  let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { continue }
            var address = String(value[..<colon])
            if address.hasPrefix("[") { address = String(address.dropFirst().dropLast()) }
            guard seen.insert("\(pid):\(port)").inserted else { continue }
            let appPath = Proc.appBundle(containing: proc.path)
            let command: String
            if let appPath {
                let app = appName(appPath)
                command = proc.name == app ? app : "\(app) · \(proc.name)"
            } else {
                command = commandSummary(Proc.arguments(of: pid), fallback: displayName(proc))
            }
            let folder = Proc.workingDirectory(of: pid)
            servers.append(Server(pid: pid, port: port, address: address, name: appPath.map(appName) ?? displayName(proc),
                                  command: command, path: proc.path, folder: folder == "/" ? nil : folder,
                                  start: proc.start, appPath: appPath))
        }
        // Servidores de desenvolvimento (fora de apps) primeiro; depois os de apps.
        return servers.sorted { ($0.appPath == nil ? 0 : 1, $0.port) < ($1.appPath == nil ? 0 : 1, $1.port) }
    }

    /// "node /Users/x/proj/node_modules/.bin/next dev" → "next dev".
    static func commandSummary(_ args: [String], fallback: String) -> String {
        guard !args.isEmpty else { return fallback }
        let parts = args.map { arg -> String in
            arg.hasPrefix("/") ? (arg as NSString).lastPathComponent : arg
        }
        let text = parts.joined(separator: " ")
        return text.count > 120 ? String(text.prefix(117)) + "…" : text
    }

    // MARK: Inicialização

    static func launchItems() -> [LaunchItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders: [(String, LaunchItem.Scope)] = [
            ("\(home)/Library/LaunchAgents", .user),
            ("/Library/LaunchAgents", .global),
            ("/Library/LaunchDaemons", .daemon),
        ]
        // Carregados na sessão do usuário: "PID  Status  Label".
        var loaded: [String: pid_t?] = [:]
        for line in Shell.run("/bin/launchctl", ["list"]).output.split(separator: "\n").dropFirst() {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 3 else { continue }
            loaded[String(columns[2])] = pid_t(columns[0])
        }
        let disabled = disabledLabels()

        var items: [LaunchItem] = []
        for (folder, scope) in folders {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            for file in files where file.hasSuffix(".plist") {
                let plistPath = "\(folder)/\(file)"
                guard let data = FileManager.default.contents(atPath: plistPath),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
                let label = plist["Label"] as? String ?? (file as NSString).deletingPathExtension
                let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
                let broken = program.map { $0.hasPrefix("/") && !FileManager.default.fileExists(atPath: $0) } ?? false
                let keepAlive = (plist["KeepAlive"] as? Bool) ?? (plist["KeepAlive"] is [String: Any])
                items.append(LaunchItem(label: label, plistPath: plistPath, program: program, scope: scope,
                                        isLoaded: loaded[label] != nil, runningPID: loaded[label] ?? nil,
                                        isDisabled: disabled.contains(label) || (plist["Disabled"] as? Bool ?? false),
                                        isBroken: broken, runAtLoad: plist["RunAtLoad"] as? Bool ?? false, keepAlive: keepAlive))
            }
        }
        return items.sorted { ($0.scope == .user ? 0 : 1, $0.label.lowercased()) < ($1.scope == .user ? 0 : 1, $1.label.lowercased()) }
    }

    /// Rótulos desligados na sessão do usuário ("label" => disabled / true).
    static func disabledLabels() -> Set<String> {
        let output = Shell.run("/bin/launchctl", ["print-disabled", "gui/\(Proc.myUID)"]).output
        var result = Set<String>()
        for line in output.split(separator: "\n") {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let state = parts[1].trimmingCharacters(in: .whitespaces)
            if state == "disabled" || state == "true" { result.insert(label) }
        }
        return result
    }
}
