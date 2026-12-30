import Foundation

/// Only display fields are sent between paired devices. No process IDs, command lines or serve targets.
public struct SharedPage: Codable, Sendable {
    public let title: String
    public let project: String?
    public let links: [PageLink]
    public let running: Bool
    public let unresponsive: Bool?

    public init?(_ page: Page) {
        guard page.group != .other else { return nil }
        title = page.title
        project = page.project
        running = page.isRunning
        unresponsive = page.isUnresponsive ? true : nil
        // Prefer the existing network address. Only local-only pages need a tunnel.
        links = page.links.filter { page.group == .local || $0.kind != .local }
    }

    public static func decode(_ data: Data, from peer: Device) throws -> [Page] {
        let items = try JSONDecoder().decode([SharedPage].self, from: data)
        var seen: Set<String> = []
        return try items.map { item in
            guard item.title.utf8.count <= 8192, item.links.count <= 64, let first = item.links.first,
                  item.links.allSatisfy({ $0.kind == .local || URL(string: $0.url)?.host()?.lowercased() == peer.dns }),
                  item.links.allSatisfy({ $0.validRemoteLink && seen.insert($0.url).inserted }),
                  !item.links.contains(where: { $0.kind == .local }) || item.links.count == 1
            else { throw CocoaError(.coderReadCorrupt) }
            return Page(id: "peer:" + peer.id + ":" + first.url, title: item.title, project: item.project,
                        group: first.kind == .local ? .local : .tailscale, note: nil, links: item.links,
                        isRunning: item.running, localPort: nil, keys: [], isUnresponsive: !item.running && item.unresponsive == true)
        }
    }
}

extension Page {
    public var sourceID: String? {
        guard id.hasPrefix("peer:") else { return nil }
        return id.split(separator: ":", maxSplits: 2).dropFirst().first.map(String.init)
    }
    public var isRemote: Bool { sourceID != nil }
}

extension PageLink {
    var validRemoteLink: Bool {
        guard (1...65535).contains(port), let parts = URLComponents(string: url),
              let scheme = parts.scheme, ["http", "https"].contains(scheme),
              parts.user == nil, parts.password == nil,
              (parts.port ?? (scheme == "https" ? 443 : 80)) == port,
              let host = parts.host else { return false }
        if kind == .local { return url == "\(scheme)://localhost:\(port)/" }
        return host.hasSuffix(".ts.net") && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }
    }
}
