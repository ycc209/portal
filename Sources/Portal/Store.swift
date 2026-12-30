import AppKit
import Observation
import PortalCore
import ServiceManagement

/// Looks round every few seconds and keeps the list of pages.
@MainActor @Observable
final class Store {
    let pairing = Pairing()
    let previews = PreviewPool()
    let navigation = PortalNavigation()
    let history = ProjectHistory()
    let manager: ServiceCenter
    @ObservationIgnored private var runtime: Runtime?
    private struct Runtime: Sendable {
        let listeners: [Listener]
        let origins: [Int:ProjectOrigin]
        let owners: PortOwners
        let usage: [Int32:UsageSample]
    }
    @ObservationIgnored private var pendingJournal: Task<Void, Never>?
    var library: Library {
        didSet { defaults.set(try? JSONEncoder().encode(library), forKey: "library-v1") }
    }
    var favoritesOnly = false
    var shortcut = 0 {
        didSet { defaults.set(shortcut, forKey: "searchHotKey"); registerShortcut() }
    }
    var shortcutWarning: String?
    @ObservationIgnored var registerShortcut: () -> Void = {}
    @ObservationIgnored var launchSearch: () -> Void = {}

    var hiddenKeys: Set<String> { memory.hidden }
    var allPages: [Page] { pages + pairing.paired.flatMap { pairing.remote[$0.id] ?? [] } }
    var visible: [Page] { allPages.filter { $0.group != .other && (!favoritesOnly || library.favorite($0)) } }
    var pinned: [Page] { visible.filter(library.pinned) }
    func origin(_ page: Page) -> String {
        guard let source = page.sourceID else { return "這台 Mac" }
        return pairing.paired.first { $0.id == source }?.name ?? "遠端 Mac"
    }
    func results(_ query: String) -> [Page] {
        var names = ["": pairing.me?.name ?? Host.current().localizedName ?? ""]
        for peer in pairing.paired { names[peer.id] = peer.name + " " + peer.dns + " " + peer.ip }
        return library.search(allPages, query: query, devices: names)
    }
    func resolved(_ page: Page, preview: UUID? = nil) -> URL? {
        guard page.isRunning, let selected = mainLink(page), page.links.contains(selected) else { return nil }
        if let id = page.sourceID {
            guard pairing.remote[id]?.contains(page) == true else { return nil }
            if selected.kind == .local { return pairing.localURL(page, preview: preview) }
        }
        return URL(string: selected.url)
    }
    @discardableResult func copyPage(_ page: Page, to board: NSPasteboard = .general) -> Bool {
        guard let url = resolved(page) else { problem = "頁面已離線，請重新整理後再試。"; return false }
        board.clearContents()
        return board.setString(url.absoluteString, forType: .string)
    }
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

    struct Probe {
        let listener: Listener
        let started: Date?
        let token = UUID()
        var site: Site?
        var stalled = false
        var isBusy = false
        var attempts = 0
        var nextTry = Date.distantPast

        mutating func finish(site fresh: Site?, responded: Bool, previousTitle: String?, served: Bool, now: Date) {
            isBusy = false
            if let fresh { site = fresh }
            else if stalled && responded {
                // A previously unresponsive port must serve a web page again before sharing resumes.
                site = nil
            }
            if !responded && site == nil, let previousTitle {
                site = Site(title: previousTitle, icon: nil)
            }
            stalled = !responded && (site != nil || served)
            if stalled { nextTry = now.addingTimeInterval(10) }
            else if site != nil || served { nextTry = now.addingTimeInterval(30) }
            else { nextTry = now.addingTimeInterval([5, 5, 10, 30, 60][safe: attempts - 1] ?? 300) }
        }
    }

    init() {
        let environment = ProcessInfo.processInfo.environment
        // Both are only for trying the app out without touching the real Tailscale settings or the real list.
        let config = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Portal")
            .appending(path: "Management/settings.json")
        manager = ServiceCenter(file: environment["PORTAL_STORE"] == nil ? config : nil)
        source = Tailscale(override: environment["PORTAL_TAILSCALE"])
        defaults = environment["PORTAL_STORE"].flatMap(UserDefaults.init(suiteName:)) ?? .standard
        library = defaults.data(forKey: "library-v1").flatMap { try? JSONDecoder().decode(Library.self, from: $0) } ?? Library()
        shortcut = defaults.integer(forKey: "searchHotKey")
        memory = defaults.data(forKey: "memory").flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
        notifiesLocal = !defaults.bool(forKey: "quietLocal")
        defaults.removeObject(forKey: "miniShared")
        defaults.removeObject(forKey: "connectionReport")
    }

    func start() {
        pairing.management = manager
        history.start(self, defaults: defaults)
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
        let local = pages.filter { $0.group != .other }
        var info: [String: Any] = ["listening": pairing.listening, "error": pairing.error ?? "",
                                   "localCount": local.count, "unresponsiveCount": local.filter(\.isUnresponsive).count,
                                   "paired": pairing.paired.map(\.id), "ports": pairing.remote.mapValues { $0.flatMap(\.links).map(\.port) }]
        if let id = option("--check-peer"), let port = option("--check-port").flatMap(Int.init),
           let page = pairing.remote[id]?.first(where: { $0.group == .local && $0.links.first?.port == port }),
           let url = pairing.localURL(page) { info["loopback"] = url.absoluteString }
        if let data = try? JSONSerialization.data(withJSONObject: info) {
            defaults.set(data, forKey: "connectionReport")
        }
    }

    func refresh() {
        previews.refresh()
        pairing.update()
        for port in Array(probes.keys) {
            probes[port]?.nextTry = .distantPast
            probes[port]?.attempts = 0
        }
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
        let found = await sockets
        runtime = found
        if let found { listeners = found.listeners }

        let ports = Set(listeners.map(\.port))
        for port in icons.keys where !ports.contains(port) { icons[port] = nil }
        probes = probes.filter { ports.contains($0.key) }
        for listener in listeners { probe(listener) }
        rebuild()
        findNew()
        previews.prune(Set(allPages.filter { $0.group != .other && $0.isRunning }.map(\.libraryKey)))
        isReady = true
        if let found {
            pendingJournal?.cancel()
            pendingJournal = Task {
                // Let fast localhost probes join the same scan, including after a relaunch.
                try? await Task.sleep(for: .milliseconds(850))
                guard !Task.isCancelled else { return }
                history.update(self, sources: found.origins)
            }
        }
    }

    nonisolated static func currentListener(_ port: Int) async -> Listener? {
        guard let response = await runCommand("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fpcn"]) else { return nil }
        let text = String(decoding: response.output, as: UTF8.self)
        guard Listeners.holders(of: port, in: text).count == 1,
              let socket = Listeners.parse(text).first(where: { $0.port == port }) else { return nil }
        return Listeners.describe(socket)
    }

    private nonisolated static func readListeners() async -> Runtime? {
        // lsof ends with 1 when it could not look into some process, and still prints the rest.
        guard let result = await runCommand("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]), !result.output.isEmpty else { return nil }
        let all = Listeners.parse(String(decoding: result.output, as: UTF8.self))
            .filter { $0.pid != getpid() }.map { Listeners.describe($0) }
        var sources: [Int: ProjectOrigin] = [:]
        for listener in all where listener.app == nil { sources[listener.port] = ProjectOrigin.capture(listener) }
        let usage = await UsageSample.read(Set(sources.values.map(\.pid)))
        return Runtime(listeners: all, origins: sources, owners: PortOwners(String(decoding: result.output, as: UTF8.self)), usage: usage)
    }

    private func probe(_ listener: Listener) {
        let port = listener.port
        let origin = runtime?.origins[port]
        var entry = probes[port] ?? Probe(listener: listener, started: origin?.started)
        if entry.listener != listener || entry.started != origin?.started {
            entry = Probe(listener: listener, started: origin?.started)
            icons[port] = nil
        }
        let served = addresses?.contains { $0.backendPort == port } == true
        guard !entry.isBusy, Date() >= entry.nextTry,
              served || listener.app == nil || entry.attempts < 2 else { return }
        let prior = history.recording && entry.site == nil ? history.journal?.lastSite(listener, origin: origin) : nil
        let token = entry.token
        let lightweight = entry.site != nil && !entry.stalled && entry.attempts > 0
        let secure = entry.site?.isSecure ?? false
        let known = prior != nil || served || entry.site != nil
        entry.isBusy = true
        entry.attempts += 1
        probes[port] = entry
        Task {
            let result: (site: Site?, responded: Bool)
            if lightweight {
                result = (nil, await SiteReader.responds(port: port, secure: secure))
            } else {
                result = await SiteReader.inspect(port: port, isApp: listener.app != nil, known: known)
            }
            guard var current = probes[port], current.token == token else { return }
            let wasStalled = current.stalled
            current.finish(site: result.site, responded: result.responded, previousTitle: prior, served: served, now: .now)
            probes[port] = current
            if let site = result.site { icons[port] = site.icon.flatMap(NSImage.init(data:)) }
            if result.site != nil || wasStalled != current.stalled { rebuild() }
        }
    }

    private func rebuild() {
        let sites = probes.compactMapValues(\.site)
        for address in addresses ?? [] {
            if let port = address.backendPort, let title = sites[port]?.title { memory.titles[Pages.tailKey(address)] = title }
        }
        let next = Pages.build(addresses: addresses ?? [], listeners: listeners, sites: sites, memory: memory,
                               unresponsive: Set(probes.filter { $0.value.stalled }.keys))
        if next != pages { pages = next }
        if let runtime {
            manager.update(next, listeners: listeners, origins: runtime.origins, owners: runtime.owners, samples: runtime.usage)
        } else {
            manager.update([], listeners: [], origins: [:], owners: PortOwners(""), samples: [:])
        }
        pairing.publish(next, listeners: listeners)
        unread.formIntersection(next.map(\.id))
    }

    private func findNew() {
        let now = Date(), local = pages.filter { $0.group == .local && $0.isRunning }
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

    /// Default link for previews, copying and quick search: the Tailscale one, or localhost while Tailscale is off.
    func mainLink(_ page: Page) -> PageLink? {
        tailscale == .connected ? page.links.first : page.links.last
    }

    @ObservationIgnored var openWebsite: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    func open(_ link: PageLink, of page: Page) {
        guard page.isRunning else { return }
        if let id = page.sourceID {
            guard pairing.remote[id]?.contains(page) == true, page.links.contains(link) else { return }
            if link.kind == .local {
                guard let url = pairing.localURL(page) else {
                    problem = "無法開啟遠端頁面，請確認兩台 Mac 的連線後再試。"
                    return
                }
                _ = openWebsite(url)
                return
            }
        }
        unread.remove(page.id)
        if let url = URL(string: link.url), openWebsite(url) { manager.opened(page) }
    }

    func markRead(_ id: String) {
        unread.remove(id)
        if let page = pages.first(where: { $0.id == id }) { manager.opened(page) }
    }
    func markAllRead() { unread = [] }

    func copy(_ link: PageLink) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.url, forType: .string)
    }

    func rename(_ page: Page, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for key in page.keys { memory.names[key] = name.isEmpty ? nil : name }
        rebuild()
        history.update(self)
    }

    func setHidden(_ page: Page, _ hidden: Bool) {
        if hidden { memory.hidden.formUnion(page.keys) } else { memory.hidden.subtract(page.keys) }
        rebuild()
        history.update(self)
    }

    // MARK: closing a page and moving it

    func canChange(_ link: PageLink) -> Bool {
        guard let page = pages.first(where: { $0.links.contains(link) }) else { return false }
        return !manager.protected(page)
    }

    /// The Tailscale address behind a link, when this app can take it down.
    func address(_ link: PageLink) -> TailAddress? {
        link.kind == .local ? nil : addresses?.first { $0.url == link.url && !$0.isForeground }
    }

    /// Takes a Tailscale address down. The program keeps running. Returns what went wrong, in words for the user.
    func unshare(_ link: PageLink) async -> String? {
        guard canChange(link) else { return "此服務受保護或已變更。" }
        guard let address = address(link), let words = ServeChange.remove(address) else { return "這個網址已經不在了。" }
        let refusal = await source.change(words)
        await lookAgain()
        return refusal.map { "Tailscale 沒有關掉它：\($0)" }
    }

    /// Puts a Tailscale address on another port. The new one is made first, so that a refusal leaves the old one as it was.
    func move(_ link: PageLink, to port: Int) async -> String? {
        guard canChange(link) else { return "此服務受保護或已變更。" }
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
