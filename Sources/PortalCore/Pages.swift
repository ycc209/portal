import Foundation

public struct PageLink: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case tailscale, everyone, local }
    public let kind: Kind
    public let url: String
    public let port: Int
    public var id: String { url }
}

/// One row in the portal. A page that has both a Tailscale address and a localhost address is one row with two links.
public struct Page: Identifiable, Hashable, Sendable {
    public enum Group: Sendable { case tailscale, local, other }
    public enum Note: Hashable, Sendable { case hidden, app(String), temporary }

    public let id: String
    public let title: String
    public let project: String?
    public let group: Group
    public let note: Note?
    public let links: [PageLink]
    public let isRunning: Bool
    /// The port on this Mac that answers, if any.
    public let localPort: Int?
    /// What the page is remembered by, so that a name or "hidden" survives a restart. One per address.
    public let keys: [String]
    /// The listener is still owned by the service, but the website did not answer.
    public internal(set) var isUnresponsive = false
}

/// What the user decided and what was seen before.
public struct Memory: Codable, Equatable, Sendable {
    public var names: [String: String] = [:]
    public var hidden: Set<String> = []
    /// The last title of each page, for a Tailscale page whose program is not running.
    public var titles: [String: String] = [:]
    /// Nil until the first look round: what is already there then is not news.
    public var seen: Set<String>?
    public init() {}
}

public enum Pages {
    /// macOS hands out ports from here up when a program does not ask for one. They change at every start.
    static let firstTemporaryPort = 49152

    public static func localKey(_ listener: Listener) -> String { "local:\(listener.port):\(listener.project ?? listener.command)" }
    public static func tailKey(_ address: TailAddress) -> String { "tail:\(address.url)" }

    public static func build(addresses: [TailAddress], listeners: [Listener], sites: [Int: Site], memory: Memory, unresponsive: Set<Int> = []) -> [Page] {
        let byPort = Dictionary(listeners.map { ($0.port, $0) }, uniquingKeysWith: { first, _ in first })
        var pages: [Page] = []

        func add(id: String, addresses: [TailAddress], port: Int?) {
            let listener = port.flatMap { byPort[$0] }, site = port.flatMap { sites[$0] }
            // The private address first: it is the one to use when there is also a public one.
            var links = addresses.sorted { !$0.isPublic && $1.isPublic }.map { PageLink(kind: $0.isPublic ? .everyone : .tailscale, url: $0.url, port: $0.port) }
            if let port, listener != nil { links.append(PageLink(kind: .local, url: "\(site?.isSecure == true ? "https" : "http")://localhost:\(port)/", port: port)) }
            let keys = addresses.map(tailKey) + (listener.map { [localKey($0)] } ?? [])
            func remembered(_ table: [String: String]) -> String? { keys.lazy.compactMap { table[$0] }.first }

            let note: Page.Note? = if keys.contains(where: memory.hidden.contains) { .hidden }
                else if !addresses.isEmpty { nil }
                else if let app = listener?.app { .app(app) }
                else if let port, port >= firstTemporaryPort { .temporary }
                else { nil }
            let title = remembered(memory.names) ?? site?.title ?? remembered(memory.titles) ?? listener?.project
                ?? port.map { "localhost:\($0)" } ?? addresses[0].url
            let stalled = listener.map { unresponsive.contains($0.port) } ?? false
            pages.append(Page(id: id, title: title, project: listener?.project, group: note != nil ? .other : addresses.isEmpty ? .local : .tailscale,
                              note: note, links: links, isRunning: !stalled && (port == nil || listener != nil),
                              localPort: port, keys: keys, isUnresponsive: stalled))
        }

        for (port, group) in Dictionary(grouping: addresses.filter { $0.backendPort != nil }, by: { $0.backendPort! }) {
            add(id: "port:\(port)", addresses: group, port: port)
        }
        for address in addresses where address.backendPort == nil { add(id: address.url, addresses: [address], port: nil) }
        let served = Set(addresses.compactMap(\.backendPort))
        for listener in listeners where !served.contains(listener.port) && sites[listener.port] != nil {
            add(id: "port:\(listener.port)", addresses: [], port: listener.port)
        }
        return pages.sorted { ($0.links.first?.port ?? 0, $0.id) < ($1.links.first?.port ?? 0, $1.id) }
    }

    /// Compares what is there now with what was seen before, updates `memory.seen`, and returns the keys that are new.
    /// `addresses` is nil when Tailscale did not answer. `settled` holds the localhost pages that have been up for a few seconds.
    public static func takeNew(addresses: [TailAddress]?, listeners: [Listener], settled: Set<String>, memory: inout Memory) -> Set<String> {
        let tails = addresses.map { Set($0.map(tailKey)) }
        guard var seen = memory.seen else {
            // Wait for Tailscale's first answer, or everything on it would be called new.
            if let tails { memory.seen = tails.union(listeners.map(localKey)) }
            return []
        }
        let new = (tails ?? []).union(settled).subtracting(seen)
        // An address that was taken down is forgotten, so putting it back is news again.
        if let tails { seen = seen.filter { !$0.hasPrefix("tail:") || tails.contains($0) } }
        memory.seen = seen.union(new)
        return new
    }
}
