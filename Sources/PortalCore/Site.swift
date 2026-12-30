import Foundation

/// What a port on this Mac answered when asked for its front page.
public struct Site: Sendable {
    public let title: String?
    public let icon: Data?
    public let isSecure: Bool

    public init(title: String?, icon: Data?, isSecure: Bool = false) {
        self.title = title; self.icon = icon; self.isSecure = isSecure
    }
}

public enum SiteReader {
    /// Nil when the port has no web page: a database, an app's private channel, a plain API.
    public static func read(port: Int, isApp: Bool, preview: Bool = false) async -> Site? {
        await inspect(port: port, isApp: isApp, preview: preview).site
    }

    /// Do not treat a JSON response, an HTTP error or an authentication challenge as a timeout.
    public static func inspect(port: Int, isApp: Bool, preview: Bool = false, known: Bool = false) async -> (site: Site?, responded: Bool) {
        var responded = false
        let session = URLSession(configuration: configuration(timeout: preview ? 2 : (isApp ? 3 : known ? 5 : 12)), delegate: LocalOnly(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        for scheme in isApp ? ["http"] : ["http", "https"] {
            guard let url = URL(string: "\(scheme)://localhost:\(port)/"),
                  let (body, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse else { continue }
            responded = true
            let redirected = (300..<400).contains(http.statusCode)
            let isPage = http.mimeType == "text/html" && http.statusCode < (isApp ? 400 : 500)
            // A server that only speaks https answers a plain request with 400.
            if http.statusCode == 400 && scheme == "http" { continue }
            guard isPage || (redirected && !isApp) else { return (nil, true) }
            let html = String(decoding: body.prefix(600_000), as: UTF8.self)
            let icon = preview ? nil : await self.icon(in: html, page: http.url ?? url, session: session)
            return (Site(title: HTML.title(html), icon: icon, isSecure: scheme == "https"), true)
        }
        return (nil, responded)
    }

    /// Periodic check of an already identified site. Stop at the HTTP headers.
    public static func responds(port: Int, secure: Bool, timeout: TimeInterval = 5) async -> Bool {
        guard let url = URL(string: "\(secure ? "https" : "http")://localhost:\(port)/") else { return false }
        let session = URLSession(configuration: configuration(timeout: timeout), delegate: LocalOnly(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let (_, response) = try? await session.bytes(from: url) else { return false }
        return response is HTTPURLResponse
    }

    private static func icon(in html: String, page: URL, session: URLSession) async -> Data? {
        let address = HTML.iconAddress(html) ?? "/favicon.ico"
        if address.hasPrefix("data:") { return HTML.inlineData(address) }
        guard let url = URL(string: address, relativeTo: page)?.absoluteURL else { return nil }
        guard LocalOnly.isLocal(url), let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType != "text/html", data.count < 2_000_000 else { return nil }
        return data
    }

    private static func configuration(timeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.connectionProxyDictionary = [:]
        return configuration
    }
}

/// Keeps every request on this Mac: a redirect to an outside site is not followed, and only localhost may use its own certificate.
private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    static func isLocal(_ url: URL?) -> Bool { ["localhost", "127.0.0.1", "::1"].contains(url?.host() ?? "") }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        Self.isLocal(request.url) ? request : nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.host == "localhost", let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}

enum HTML {
    static func title(_ html: String) -> String? {
        guard let match = html.firstMatch(of: /(?is)<title[^>]*>(.*?)<\/title>/) else { return nil }
        let text = decode(String(match.1)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    static func iconAddress(_ html: String) -> String? {
        for tag in html.matches(of: /(?is)<link\b(?:[^>"']|"[^"]*"|'[^']*')*>/) {
            let text = String(tag.0)
            guard let rel = attribute("rel", in: text)?.lowercased().split(separator: " "), rel.contains("icon") || rel.contains("apple-touch-icon") else { continue }
            if let href = attribute("href", in: text) { return decode(href) }
        }
        return nil
    }

    /// The picture inside a "data:" address. Foundation's URL encodes the % signs a second time, so it is read by hand.
    static func inlineData(_ address: String) -> Data? {
        guard let comma = address.firstIndex(of: ",") else { return nil }
        let raw = String(address[address.index(after: comma)...]), text = raw.removingPercentEncoding ?? raw
        return address[..<comma].lowercased().hasSuffix(";base64") ? Data(base64Encoded: text, options: .ignoreUnknownCharacters) : Data(text.utf8)
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let regex = try? Regex("(?is)\\s\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"), let match = tag.firstMatch(of: regex) else { return nil }
        return (1...3).lazy.compactMap { match.output[$0].substring.map(String.init) }.first
    }

    static func decode(_ text: String) -> String {
        text.replacing(/&(?:#(\d+)|#[xX]([0-9a-fA-F]+)|(amp|lt|gt|quot|apos|nbsp|middot|ndash|mdash|hellip));/) { match in
            if let name = match.3 {
                return ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "middot": "·", "ndash": "–", "mdash": "—", "hellip": "…"][String(name)]!
            }
            let code = match.1.flatMap { UInt32($0) } ?? match.2.flatMap { UInt32($0, radix: 16) }
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
    }
}
