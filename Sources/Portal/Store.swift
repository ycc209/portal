import AppKit
import Observation
import PortalCore
import ServiceManagement

/// Looks round every few seconds and keeps the list of pages.
@MainActor @Observable
final class Store {
    let pairing = Pairing()
    var showsDevices = false
    @ObservationIgnored private var readLaunchOptions = false
    private(set) var pages: [Page] = []
    private(set) var tailscale: TailscaleState = .connected
    private(set) var icons: [Int: NSImage] = [:]
    private(set) var isReady = false
    /// Ids of pages that appeared and have not been opened or looked at yet.
    private(set) var unread: Set<String> = []
    var notifiesLocal: Bool { didSet { defaults.set(!notifiesLocal, forKey: "quietLocal") } }
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    var problem: String?
    /// macOS will not show this app's messages: not allowed yet, or turned off in System Settings.
    var messagesAreOff = false

    @ObservationIgnored var onNew: ([Page]) -> Void = { _ in }
    /// Runs after every look round.
    @ObservationIgnored var onScan: () async -> Void = {}

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let source: Tailscale
    @ObservationIgnored private var memory: Memory { didSet { if memory != oldValue { save() } } }
    @ObservationIgnored private var addresses: [TailAddress]?
    @ObservationIgnored private var listeners: [Listener] = []
    @ObservationIgnored private var probes: [Int: Probe] = [:]
    @ObservationIgnored private var firstSeen: [String: Date] = [:]
    @ObservationIgnored private var isScanning = false
    @ObservationIgnored private var tailscaleAnswered = false
    /// Addresses this app made itself by moving a page. They are not news.
    @ObservationIgnored private var ownKeys: Set<String> = []

    private struct Probe {
        let pid: Int32
        var site: Site?
        var isBusy = false
        var attempts = 0
        var nextTry = Date.distantPast
    }

    init() {
        let environment = ProcessInfo.processInfo.environment
        // Both are only for trying the app out without touching the real Tailscale settings or the real list.
        source = Tailscale(override: environment["PORTAL_TAILSCALE"])
        defaults = environment["PORTAL_STORE"].flatMap(UserDefaults.init(suiteName:)) ?? .standard
        memory = defaults.data(forKey: "memory").flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
        notifiesLocal = !defaults.bool(forKey: "quietLocal")
        defaults.removeObject(forKey: "miniShared")
        defaults.removeObject(forKey: "connectionReport")
    }

    func start() {
        Task {
            var tick = 0
            while !Task.isCancelled {
                pairing.update(pairOnly: tick % 5 != 0)
                reportIfRequested()
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
        Task {
            var round = 0
            while !Task.isCancelled {
                // Tailscale changes rarely and is the slower one to ask, so ask it every other time.
                await scan(askTailscale: round % 2 == 0)
                round += 1
                await onScan()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // Optional local CLI switches for headless Macs. Pairing still needs consent on the other machine.
    private func option(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i+1]
    }

    private func handleLaunchOptions() {
        guard pairing.listening, !readLaunchOptions else { return }
        readLaunchOptions = true
        if let id = option("--forget-peer") { pairing.forget(id) }
        if let id = option("--pair-with"), let peer = pairing.devices.first(where: { $0.id == id }) {
            pairing.startPairing(peer, shareLocal: CommandLine.arguments.contains("--share-local"))
        }
    }

    private func reportIfRequested() {
        guard CommandLine.arguments.contains("--portal-report") else { return }
        var info: [String: Any] = ["listening": pairing.listening, "error": pairing.error ?? "",
                                   "paired": pairing.paired.map(\.id), "ports": pairing.remote.mapValues { $0.flatMap(\.links).map(\.port) }]
        if let id = option("--check-peer"), let port = option("--check-port").flatMap(Int.init),
           let page = pairing.remote[id]?.first(where: { $0.group == .local && $0.links.first?.port == port }),
           let url = pairing.localURL(page) { info["loopback"] = url.absoluteString }
        if let data = try? JSONSerialization.data(withJSONObject: info) {
            defaults.set(data, forKey: "connectionReport")
        }
    }

    func refresh() {
        pairing.update()
        probes = probes.filter { $0.value.isBusy }
        Task { await scan(askTailscale: true) }
    }

    private func scan(askTailscale: Bool) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        async let answer = askTailscale ? source.read() : nil
        async let sockets = Self.readListeners()
        if let answer = await answer {
            tailscale = answer.state
            pairing.configure(answer.network)
            handleLaunchOptions()
            addresses = answer.addresses ?? addresses
            // Without an answer nothing can be said about what is new, so the check below waits.
            tailscaleAnswered = answer.addresses != nil
        }
        if let found = await sockets { listeners = found.filter { $0.pid != getpid() } }

        let ports = Set(listeners.map(\.port))
        probes = probes.filter { ports.contains($0.key) }
        for listener in listeners { probe(listener) }
        rebuild()
        findNew()
        isReady = true
    }

    private nonisolated static func readListeners() async -> [Listener]? {
        // lsof ends with 1 when it could not look into some process, and still prints the rest.
        guard let result = await runCommand("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]), !result.output.isEmpty else { return nil }
        return Listeners.parse(String(decoding: result.output, as: UTF8.self)).map { Listeners.describe($0) }
    }

    /// Asks a port for its front page once. A program that is still starting is asked again, less and less often.
    private func probe(_ listener: Listener) {
        let port = listener.port, now = Date()
        var entry = probes[port].flatMap { $0.pid == listener.pid ? $0 : nil } ?? Probe(pid: listener.pid)
        guard !entry.isBusy, entry.site == nil, now >= entry.nextTry, listener.app == nil || entry.attempts < 2 else { return }
        entry.isBusy = true
        entry.attempts += 1
        entry.nextTry = now.addingTimeInterval([5, 5, 10, 30, 60][safe: entry.attempts - 1] ?? 300)
        probes[port] = entry
        Task {
            let site = await SiteReader.read(port: port, isApp: listener.app != nil)
            guard var entry = probes[port], entry.pid == listener.pid else { return }
            entry.isBusy = false
            entry.site = site
            probes[port] = entry
            icons[port] = site?.icon.flatMap(NSImage.init(data:))
            if site != nil { rebuild() }
        }
    }

    private func rebuild() {
        let sites = probes.compactMapValues(\.site)
        for address in addresses ?? [] {
            if let port = address.backendPort, let title = sites[port]?.title { memory.titles[Pages.tailKey(address)] = title }
        }
        let next = Pages.build(addresses: addresses ?? [], listeners: listeners, sites: sites, memory: memory)
        if next != pages { pages = next }
        pairing.publish(next, listeners: listeners)
        unread.formIntersection(next.map(\.id))
    }

    private func findNew() {
        let now = Date(), local = pages.filter { $0.group == .local }
        let keys = Set(local.flatMap(\.keys))
        firstSeen = firstSeen.filter { keys.contains($0.key) }
        for key in keys where firstSeen[key] == nil { firstSeen[key] = now }
        // A test server that lives for a moment is not worth a message.
        let settled = keys.filter { now.timeIntervalSince(firstSeen[$0]!) >= 8 }

        let new = Pages.takeNew(addresses: tailscaleAnswered ? addresses : nil, listeners: listeners, settled: settled, memory: &memory).subtracting(ownKeys)
        // When Tailscale stops serving a page, its localhost address is not news.
        memory.seen?.formUnion(pages.filter { $0.group == .tailscale }.flatMap(\.keys).filter { $0.hasPrefix("local:") })
        let found = pages.filter { $0.group != .other && !new.isDisjoint(with: $0.keys) }
        guard !found.isEmpty else { return }
        unread.formUnion(found.map(\.id))
        let worthTelling = found.filter { $0.group == .tailscale || notifiesLocal }
        if !worthTelling.isEmpty { onNew(worthTelling) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(memory) { defaults.set(data, forKey: "memory") }
    }

    // MARK: what the user does

    func pages(in group: Page.Group) -> [Page] {
        // New pages first; the rest keep their place.
        let all = pages.filter { $0.group == group }
        return all.filter { unread.contains($0.id) } + all.filter { !unread.contains($0.id) }
    }

    /// The link a click on the row opens: the Tailscale one, or localhost while Tailscale is off.
    func mainLink(_ page: Page) -> PageLink? {
        tailscale == .connected ? page.links.first : page.links.last
    }

    func open(_ link: PageLink, of page: Page) {
        if let id = page.sourceID {
            guard page.isRunning, pairing.remote[id]?.contains(page) == true, page.links.contains(link) else { return }
            if link.kind == .local {
                guard let url = pairing.localURL(page) else {
                    problem = "無法開啟遠端頁面，請確認兩台 Mac 的連線後再試。"
                    return
                }
                NSWorkspace.shared.open(url)
                return
            }
        }
        unread.remove(page.id)
        if let url = URL(string: link.url) { NSWorkspace.shared.open(url) }
    }

    func markRead(_ id: String) { unread.remove(id) }
    func markAllRead() { unread = [] }

    func copy(_ link: PageLink) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.url, forType: .string)
    }

    func rename(_ page: Page, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for key in page.keys { memory.names[key] = name.isEmpty ? nil : name }
        rebuild()
    }

    func setHidden(_ page: Page, _ hidden: Bool) {
        if hidden { memory.hidden.formUnion(page.keys) } else { memory.hidden.subtract(page.keys) }
        rebuild()
    }

    // MARK: closing a page and moving it

    /// The program behind a page, when closing it closes this page and nothing else.
    func program(_ page: Page) -> Listener? {
        guard !page.isRemote else { return nil }
        return listeners.first { $0.port == page.localPort && $0.canBeStopped }
    }

    /// The Tailscale address behind a link, when this app can take it down.
    func address(_ link: PageLink) -> TailAddress? {
        link.kind == .local ? nil : addresses?.first { $0.url == link.url && !$0.isForeground }
    }

    /// Asks the page's program to quit. `force` is for one that was asked and did not.
    func stop(_ page: Page, force: Bool = false) async -> StopResult {
        guard let program = program(page) else { return .changed }
        let result = await Listeners.stop(port: program.port, expecting: program.pid, force: force)
        await lookAgain()
        return result
    }

    /// Takes a Tailscale address down. The program keeps running. Returns what went wrong, in words for the user.
    func unshare(_ link: PageLink) async -> String? {
        guard let address = address(link), let words = ServeChange.remove(address) else { return "這個網址已經不在了。" }
        let refusal = await source.change(words)
        await lookAgain()
        return refusal.map { "Tailscale 沒有關掉它：\($0)" }
    }

    /// Puts a Tailscale address on another port. The new one is made first, so that a refusal leaves the old one as it was.
    func move(_ link: PageLink, to port: Int) async -> String? {
        guard let address = address(link), let add = ServeChange.add(address, port: port), let remove = ServeChange.remove(address),
              let url = ServeChange.url(address, port: port) else { return "這個網址已經不在了。" }
        if port == address.port { return nil }
        switch ServeChange.problem(moving: address, to: port, among: addresses ?? []) {
        case .outOfRange: return "數字要在 1 到 65535 之間。"
        case .notForPublic: return "公開的網址只能用 443、8443 或 10000。"
        case .taken: return "\(port) 已經有別的頁面在用了。"
        case nil: break
        }
        if let refusal = await source.change(add) { return "Tailscale 沒有改：\(refusal)" }
        // The page keeps its name and stays hidden if it was, and it is not announced as a new one.
        let old = Pages.tailKey(address), new = "tail:\(url)"
        ownKeys.insert(new)
        memory.seen?.insert(new)
        if let name = memory.names.removeValue(forKey: old) { memory.names[new] = name }
        if let title = memory.titles.removeValue(forKey: old) { memory.titles[new] = title }
        if memory.hidden.remove(old) != nil { memory.hidden.insert(new) }
        let refusal = await source.change(remove)
        await lookAgain()
        return refusal.map { "新的網址開好了，但舊的沒有關掉：\($0)" }
    }

    /// A look round that waits its turn, so that the list shows what was just done.
    private func lookAgain() async {
        while isScanning { try? await Task.sleep(for: .milliseconds(100)) }
        await scan(askTailscale: true)
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "沒有改成功：\(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
