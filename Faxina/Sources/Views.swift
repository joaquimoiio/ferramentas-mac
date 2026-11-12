import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let path = ProcessInfo.processInfo.environment["FAXINA_DUMP"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            var out = ""
            func walk(_ view: NSView, _ depth: Int) {
                let text = (view as? NSTextField)?.stringValue ?? ""
                out += String(repeating: "  ", count: depth) + "\(type(of: view)) \(view.frame) hidden=\(view.isHidden) alpha=\(view.alphaValue) \(text)\n"
                view.subviews.forEach { walk($0, depth + 1) }
            }
            for window in NSApp.windows {
                out += "WINDOW \(window.title) \(window.frame) visible=\(window.isVisible)\n"
                if let root = window.contentView?.superview { walk(root, 0) }
            }
            try? out.write(toFile: path, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}

struct FaxinaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()

    var body: some Scene {
        Window("Faxina", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 860, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        }
        .defaultSize(width: 980, height: 640)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("Atualizar") { store.refresh() }.keyboardShortcut("r")
            }
        }
    }
}

// MARK: - Formatação

enum Fmt {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func since(_ date: Date?) -> String {
        guard let date else { return "?" }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "menos de 1 min" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        if seconds < 86400 { return "\(seconds / 3600) h \(seconds % 3600 / 60) min" }
        return "\(seconds / 86400) d \(seconds % 86400 / 3600) h"
    }

    static func home(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(_ path: String) -> NSImage {
        if let icon = cache[path] { return icon }
        let icon = path.isEmpty
            ? NSWorkspace.shared.icon(for: .unixExecutable)
            : NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}

// MARK: - Janela

enum Section: String, CaseIterable, Identifiable {
    case idle, servers, stuck, usage, startup, exceptions
    var id: Self { self }

    var title: String {
        switch self {
        case .idle: return "Apps sem janela"
        case .servers: return "Servidores em portas"
        case .stuck: return "Travados e órfãos"
        case .usage: return "Memória e CPU"
        case .startup: return "Inicialização"
        case .exceptions: return "Exceções"
        }
    }

    var symbol: String {
        switch self {
        case .idle: return "macwindow.badge.plus"
        case .servers: return "network"
        case .stuck: return "exclamationmark.triangle"
        case .usage: return "memorychip"
        case .startup: return "power"
        case .exceptions: return "shield.lefthalf.filled"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: Store
    @State private var section: Section?

    init(section: Section = .idle) {
        _section = State(initialValue: section)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(Section.allCases) { item in
                    Label(item.title, systemImage: item.symbol)
                        .badge(count(item))
                        .tag(item)
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
            .safeAreaInset(edge: .bottom) { MemoryFooter() }
        } detail: {
            Group {
                switch section ?? .idle {
                case .idle: IdleAppsView()
                case .servers: ServersView()
                case .stuck: StuckView()
                case .usage: UsageView()
                case .startup: StartupView()
                case .exceptions: ExceptionsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .toolbar {
                ToolbarItem {
                    Button { store.refresh() } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
                        .help("Analisar de novo (⌘R). Atualiza sozinho a cada 3 s.")
                }
            }
        }
        .onAppear { store.start() }
    }

    private func count(_ section: Section) -> Int {
        switch section {
        case .idle: return store.idle.count
        case .servers: return store.servers.count
        case .stuck: return store.stuck.count
        case .startup: return store.launchItems.filter { $0.isBroken }.count
        case .usage, .exceptions: return 0
        }
    }
}

struct MemoryFooter: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let used = store.snapshot.memoryUsed
        let total = max(store.snapshot.memoryTotal, 1)
        let fraction = Double(used) / Double(total)
        VStack(alignment: .leading, spacing: 4) {
            Text("Memória em uso").font(.caption).foregroundStyle(.secondary)
            ProgressView(value: min(fraction, 1))
                .tint(fraction > 0.85 ? .red : fraction > 0.7 ? .orange : .green)
            Text("\(Fmt.bytes(used)) de \(Fmt.bytes(total))").font(.caption.monospacedDigit())
        }
        .padding(12)
    }
}

// MARK: - Peças comuns

struct SectionHeader: View {
    let title: String
    let text: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold())
                Text(text).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer()
            trailing
        }
        .padding([.horizontal, .top], 20)
        .padding(.bottom, 12)
    }
}

struct EmptyState: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.green)
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ItemIcon: View {
    let path: String
    var body: some View {
        Image(nsImage: IconCache.icon(path)).resizable().frame(width: 32, height: 32)
    }
}

/// Mostra "fechando…" / "não fechou → Forçar" para um processo, ou os botões normais.
struct PendingOr<Content: View>: View {
    @EnvironmentObject private var store: Store
    let pid: pid_t
    let name: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch store.pending[pid] {
        case .closing:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("fechando…").foregroundStyle(.secondary) }
        case .didNotClose:
            HStack(spacing: 6) {
                Text("não fechou").foregroundStyle(.orange)
                Button("Forçar…") { store.forceQuit(pid: pid, name: name) }
            }
        case nil:
            content()
        }
    }
}

struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - Apps sem janela

struct IdleAppsView: View {
    @EnvironmentObject private var store: Store
    @State private var selected = Set<pid_t>()

    var body: some View {
        let apps = store.idle
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Apps sem janela",
                          text: "Você fechou no X, mas o app continua aberto e ocupando memória. Fechar aqui é igual a ⌘Q: se tiver algo sem salvar, o próprio app pergunta.")
            if apps.contains(where: \.maybeMinimized) && !Accessibility.isTrusted {
                HStack {
                    Image(systemName: "info.circle")
                    Text("Os marcados podem estar só minimizados. Libere a Acessibilidade para o Faxina separar minimizados de fechados (opcional).")
                        .lineLimit(2)
                    Spacer()
                    Button("Liberar…") { Accessibility.request() }
                }
                .font(.callout)
                .padding(10)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            if apps.isEmpty {
                EmptyState(symbol: "checkmark.circle", text: "Nenhum app aberto sem janela.")
            } else {
                List {
                    ForEach(apps) { app in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { selected.contains(app.pid) },
                                set: { isOn in if isOn { selected.insert(app.pid) } else { selected.remove(app.pid) } }))
                                .labelsHidden()
                            ItemIcon(path: app.path)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.headline)
                                Text("\(Fmt.bytes(app.memory)) · aberto há \(Fmt.since(app.launchDate))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if app.maybeMinimized {
                                Chip(text: "pode ter janela minimizada", color: .orange)
                                    .help("O app guardou uma janela fora da tela: ou você fechou no X, ou ela está minimizada no Dock. Com a Acessibilidade liberada, o Faxina sabe qual dos dois.")
                            }
                            Spacer()
                            PendingOr(pid: app.pid, name: app.name) {
                                Button("Fechar") { store.quitApp(pid: app.pid) }
                            }
                        }
                        .padding(.vertical, 3)
                        .contextMenu {
                            Button("Nunca mexer em \(app.name)") { store.addException(app.bundleID ?? app.name) }
                            Button("Mostrar no Finder") { NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "") }
                        }
                    }
                }
                HStack {
                    Text("Total: \(Fmt.bytes(apps.reduce(0) { $0 + $1.memory }))").foregroundStyle(.secondary)
                    Spacer()
                    Button("Fechar selecionados (\(selected.intersection(apps.map(\.pid)).count))") {
                        store.quitApps(Array(selected.intersection(apps.map(\.pid))))
                        selected.removeAll()
                    }
                    .disabled(selected.intersection(apps.map(\.pid)).isEmpty)
                    Button("Fechar todos") {
                        store.quitApps(apps.map(\.pid))
                        selected.removeAll()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(16)
            }
        }
    }
}

// MARK: - Servidores

struct ServersView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let servers = store.servers
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Servidores em portas",
                          text: "Programas seus escutando numa porta (npm run dev, python, docker…). Encerrar pede para o programa sair; se ele não sair, dá para forçar.")
            if servers.isEmpty {
                EmptyState(symbol: "checkmark.circle", text: "Nenhum servidor seu rodando.")
            } else {
                List {
                    ForEach(servers) { server in
                        HStack(spacing: 12) {
                            Text(":" + String(server.port))
                                .font(.system(.title3, design: .monospaced).weight(.semibold))
                                .frame(width: 80, alignment: .leading)
                            ItemIcon(path: server.appPath ?? server.path)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.command).font(.headline).lineLimit(1).truncationMode(.middle)
                                HStack(spacing: 6) {
                                    if server.appPath != nil {
                                        Text("de um app")
                                    } else if let folder = server.folder {
                                        Text(Fmt.home(folder)).lineLimit(1).truncationMode(.head)
                                    }
                                    Text("· há \(Fmt.since(server.start)) · \(server.address == "*" ? "aberto na rede" : server.address)")
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            PendingOr(pid: server.pid, name: server.name) {
                                HStack {
                                    if server.appPath == nil {
                                        Button("Abrir") { NSWorkspace.shared.open(URL(string: "http://localhost:" + String(server.port))!) }
                                    }
                                    Button("Encerrar") { store.terminate(pid: server.pid, name: server.command) }
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .contextMenu {
                            if let folder = server.folder {
                                Button("Abrir pasta no Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
                            }
                            Button("Nunca mexer em \(server.name)") { store.addException(server.appPath ?? server.path) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Travados e órfãos

struct StuckView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let items = store.stuck
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Travados e órfãos",
                          text: "Apps com a roda colorida, processos zumbis e ferramentas de desenvolvimento que ficaram rodando sozinhas depois que o terminal fechou.")
            if !store.snapshot.unresponsiveSupported {
                Label("Este macOS não deixa saber quais apps estão sem resposta.", systemImage: "info.circle")
                    .foregroundStyle(.secondary).padding(.horizontal, 20)
            }
            if items.isEmpty {
                EmptyState(symbol: "checkmark.circle", text: "Nada travado nem esquecido.")
            } else {
                List {
                    group("Sem resposta", items.filter { $0.kind == .unresponsive })
                    group("Órfãos", items.filter { $0.kind == .orphan })
                    group("Zumbis", items.filter { $0.kind == .zombie })
                }
            }
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [StuckItem]) -> some View {
        if !items.isEmpty {
            SwiftUI.Section(title) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        ItemIcon(path: Proc.appBundle(containing: item.path) ?? item.path)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.name)  [\(item.pid)]").font(.headline)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            if item.start != nil {
                                Text("rodando há \(Fmt.since(item.start))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        actions(item)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    @ViewBuilder
    private func actions(_ item: StuckItem) -> some View {
        switch item.kind {
        case .unresponsive:
            HStack {
                Chip(text: "sem resposta", color: .red)
                Button("Forçar Encerrar…") { store.forceQuit(pid: item.pid, name: item.name) }
            }
        case .orphan:
            PendingOr(pid: item.pid, name: item.name) {
                Button("Encerrar") { store.terminate(pid: item.pid, name: item.name) }
            }
        case .zombie:
            if let parent = item.parentPID, parent > 1, let name = item.parentName {
                Button("Encerrar o pai (\(name))") { store.terminate(pid: parent, name: name) }
                    .help("Zumbi não pode ser encerrado: ele some quando o processo pai fecha.")
            } else {
                Text("some sozinho").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Memória e CPU

struct UsageView: View {
    enum Sort: String, CaseIterable { case memory = "Memória", cpu = "CPU" }
    @EnvironmentObject private var store: Store
    @State private var sort: Sort = .memory

    var body: some View {
        let groups = store.usage
            .sorted { sort == .memory ? $0.memory > $1.memory : $0.cpu > $1.cpu }
            .prefix(25)
        let top = max(sort == .memory ? Double(groups.first?.memory ?? 1) : (groups.first?.cpu ?? 1), 1)
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Memória e CPU",
                          text: "Os apps e processos seus que mais gastam agora. Os ajudantes de cada app (abas do Chrome, extensões…) são somados no app.",
                          trailing: AnyView(Picker("", selection: $sort) {
                              ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) }
                          }.pickerStyle(.segmented).frame(width: 180)))
            List {
                ForEach(Array(groups)) { group in
                    let value = sort == .memory ? Double(group.memory) : group.cpu
                    HStack(spacing: 10) {
                        ItemIcon(path: group.path)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(group.name).font(.headline)
                                if group.pids.count > 1 {
                                    Text("\(group.pids.count) processos").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            ProgressView(value: min(value / top, 1))
                                .tint(sort == .memory ? .blue : .orange)
                        }
                        Text(sort == .memory ? Fmt.bytes(group.memory) : String(format: "%.0f%%", group.cpu))
                            .font(.body.monospacedDigit()).frame(width: 90, alignment: .trailing)
                        Text(sort == .memory ? String(format: "%.0f%% CPU", group.cpu) : Fmt.bytes(group.memory))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                        PendingOr(pid: group.pids.first ?? 0, name: group.name) {
                            Button(group.isApp ? "Sair" : "Encerrar") { store.terminate(group: group) }
                        }
                        .frame(width: 130, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button("Nunca mexer em \(group.name)") { store.addException(group.bundleID ?? group.path) }
                        Button("Mostrar no Finder") { NSWorkspace.shared.selectFile(group.path, inFileViewerRootedAtPath: "") }
                    }
                }
            }
        }
    }
}

// MARK: - Inicialização

struct StartupView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let items = store.launchItems
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Inicialização",
                          text: "Serviços que abrem sozinhos com o Mac (LaunchAgents). Os do seu usuário dá para desligar e religar aqui; os de todos os usuários e do sistema só aparecem para consulta.",
                          trailing: AnyView(Button("Abrir Itens de Início…") {
                              NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                          }))
            List {
                ForEach([LaunchItem.Scope.user, .global, .daemon], id: \.self) { scope in
                    let scoped = items.filter { $0.scope == scope }
                    if !scoped.isEmpty {
                        SwiftUI.Section(scope.rawValue) {
                            ForEach(scoped) { item in row(item) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ item: LaunchItem) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(.headline)
                Text(item.program.map(Fmt.home) ?? "—").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if item.isBroken { Chip(text: "quebrado: programa não existe", color: .red) }
            if item.isDisabled {
                Chip(text: "desligado", color: .secondary)
            } else if let pid = item.runningPID {
                Chip(text: "rodando (\(pid))", color: .green)
            } else if item.isLoaded {
                Chip(text: "ligado", color: .blue)
            } else {
                Chip(text: "parado", color: .secondary)
            }
            if item.canToggle {
                if item.isDisabled {
                    Button("Religar") { store.setLaunchItem(item, enabled: true) }
                } else {
                    Button("Desligar…") { store.setLaunchItem(item, enabled: false) }
                }
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Mostrar arquivo no Finder") { NSWorkspace.shared.selectFile(item.plistPath, inFileViewerRootedAtPath: "") }
            Button("Esconder da lista (exceção)") { store.addException(item.label) }
        }
    }
}

// MARK: - Exceções

struct ExceptionsView: View {
    @EnvironmentObject private var store: Store
    @State private var newKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Exceções",
                          text: "O Faxina nunca mostra nem fecha o que estiver aqui. Adicione pelo botão direito em qualquer item, ou digite o nome do app, o bundle ID (ex.: com.tinyspeck.slackmacgap) ou o caminho.")
            HStack {
                TextField("Nome, bundle ID ou caminho", text: $newKey).onSubmit(add)
                Button("Adicionar", action: add).disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 20)
            List {
                ForEach(store.exceptions, id: \.self) { key in
                    HStack {
                        Image(systemName: "shield.lefthalf.filled").foregroundStyle(.green)
                        Text(key)
                        Spacer()
                        Button(role: .destructive) { store.removeException(key) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            Text("Além das exceções, processos do macOS (de /System, /usr/libexec…) e de outros usuários nunca aparecem.")
                .font(.caption).foregroundStyle(.secondary).padding(16)
        }
    }

    private func add() {
        store.addException(newKey)
        newKey = ""
    }
}
