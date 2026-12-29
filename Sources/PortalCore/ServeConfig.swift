import Foundation

/// One address that Tailscale serves from this Mac, e.g. https://my-mac.tail1234.ts.net:8447/
public struct TailAddress: Hashable, Sendable {
    public let url: String
    public let port: Int
    /// Funnel is on: anyone on the internet can open it, not only this tailnet.
    public let isPublic: Bool
    /// The port on this Mac behind the address. Nil when Tailscale serves a file, a folder or fixed text itself.
    public let backendPort: Int?
    /// What `tailscale serve` was given to make the address, e.g. "http://127.0.0.1:3210" or a folder. Needed to make it again on another port.
    public let target: String?
    /// A `tailscale serve` command that is still running holds the address. It goes away when that command stops, and only then.
    public let isForeground: Bool

    public init(url: String, port: Int, isPublic: Bool, backendPort: Int?, target: String? = nil, isForeground: Bool = false) {
        self.url = url; self.port = port; self.isPublic = isPublic; self.backendPort = backendPort
        self.target = target; self.isForeground = isForeground
    }
}

/// Reads the output of `tailscale serve status --json`.
public enum ServeConfig {
    private struct Config: Decodable {
        var tcp: [String: TCPHandler]?
        var web: [String: WebServer]?
        var allowFunnel: [String: Bool]?
        /// `tailscale serve` without --bg keeps its addresses here, one config per running command.
        var foreground: [String: Config]?
        enum CodingKeys: String, CodingKey {
            case tcp = "TCP", web = "Web", allowFunnel = "AllowFunnel", foreground = "Foreground"
        }
    }
    private struct TCPHandler: Decodable {
        var https: Bool?
        enum CodingKeys: String, CodingKey { case https = "HTTPS" }
    }
    private struct WebServer: Decodable {
        var handlers: [String: Handler]?
        enum CodingKeys: String, CodingKey { case handlers = "Handlers" }
    }
    private struct Handler: Decodable {
        var proxy: String?, path: String?, text: String?
        enum CodingKeys: String, CodingKey { case proxy = "Proxy", path = "Path", text = "Text" }
        var target: String? { proxy ?? path ?? text.map { "text:" + $0 } }
    }

    public static func parse(_ data: Data) throws -> [TailAddress] {
        let config = try JSONDecoder().decode(Config.self, from: data)
        var found: [String: TailAddress] = [:]
        for (part, isForeground) in [(config, false)] + (config.foreground?.values.map { ($0, true) } ?? []) {
            for (hostPort, server) in part.web ?? [:] {
                guard let colon = hostPort.lastIndex(of: ":"), let port = Int(hostPort[hostPort.index(after: colon)...]) else { continue }
                let host = String(hostPort[..<colon])
                let secure = part.tcp?[String(port)]?.https ?? (config.tcp?[String(port)]?.https ?? false)
                let isPublic = part.allowFunnel?[hostPort] ?? config.allowFunnel?[hostPort] ?? false
                let usual = secure ? 443 : 80
                let base = "\(secure ? "https" : "http")://\(host)\(port == usual ? "" : ":\(port)")"
                for (mount, handler) in server.handlers ?? [:] {
                    let url = base + (mount.hasPrefix("/") ? mount : "/" + mount)
                    found[url] = TailAddress(url: url, port: port, isPublic: isPublic, backendPort: handler.proxy.flatMap(localPort),
                                             target: handler.target, isForeground: isForeground)
                }
            }
        }
        return found.values.sorted { ($0.port, $0.url) < ($1.port, $1.url) }
    }

    /// "http://127.0.0.1:3210", "https+insecure://localhost:8443" or just "3000". Nil for another computer.
    static func localPort(_ proxy: String) -> Int? {
        if let port = Int(proxy) { return port }
        let text = proxy.contains("://") ? proxy : "http://" + proxy
        guard let parts = URLComponents(string: text), let host = parts.host else { return nil }
        guard ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased()) else { return nil }
        return parts.port ?? ((parts.scheme ?? "").hasPrefix("https") ? 443 : 80)
    }
}

/// The words to give the `tailscale` program to take an address down, or to put its page on another port. Nothing here runs anything.
public enum ServeChange {
    public enum Problem: Equatable, Sendable { case outOfRange, notForPublic, taken }

    /// Tailscale only lets the whole internet in on these.
    public static let publicPorts = [443, 8443, 10000]

    /// `tailscale serve --https=8447 off`
    public static func remove(_ address: TailAddress) -> [String]? {
        guard !address.isForeground, let place = place(address, port: address.port) else { return nil }
        return [verb(address)] + place + ["off"]
    }

    /// `tailscale serve --bg --https=9000 http://127.0.0.1:3210`
    public static func add(_ address: TailAddress, port: Int) -> [String]? {
        guard !address.isForeground, let target = address.target, let place = place(address, port: port) else { return nil }
        return [verb(address), "--bg"] + place + [target]
    }

    /// The address after a move: https://mac.ts.net:8447/ → https://mac.ts.net:9000/
    public static func url(_ address: TailAddress, port: Int) -> String? {
        guard var parts = URLComponents(string: address.url) else { return nil }
        parts.port = port == (parts.scheme == "https" ? 443 : 80) ? nil : port
        return parts.string
    }

    /// Why `address` cannot move to `port`. A port that another address uses would be taken over without a word.
    public static func problem(moving address: TailAddress, to port: Int, among addresses: [TailAddress]) -> Problem? {
        if !(1...65535).contains(port) { return .outOfRange }
        if address.isPublic && !publicPorts.contains(port) { return .notForPublic }
        return addresses.contains { $0.port == port } ? .taken : nil
    }

    private static func verb(_ address: TailAddress) -> String { address.isPublic ? "funnel" : "serve" }

    private static func place(_ address: TailAddress, port: Int) -> [String]? {
        guard let parts = URLComponents(string: address.url), let scheme = parts.scheme, ["http", "https"].contains(scheme) else { return nil }
        return ["--\(scheme)=\(port)"] + (parts.path.isEmpty || parts.path == "/" ? [] : ["--set-path=\(parts.path)"])
    }
}
