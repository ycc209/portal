import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

extension Page {
    /// Do not store a forwarded URL: its port can change each time the page opens.
    public var libraryKey: String {
        let local = keys.first { $0.hasPrefix("local:") }
        let address = links.map(\.url).sorted().first ?? id
        let identity = sourceID == nil ? local ?? address : address
        let components = [sourceID ?? "", identity, project ?? ""]
        return components.map { "\($0.utf8.count):\($0)" }.joined()
    }

    public var scannable: [PageLink] {
        links.filter { $0.kind != .local && $0.validRemoteLink }
    }
}

public struct Library: Codable, Equatable, Sendable {
    private var favorites: Set<String> = []
    private var pins: Set<String> = []
    public init() {}
    public func favorite(_ page: Page) -> Bool { favorites.contains(page.libraryKey) }
    public func pinned(_ page: Page) -> Bool { pins.contains(page.libraryKey) }
    public mutating func toggleFavorite(_ page: Page) {
        if !favorites.insert(page.libraryKey).inserted { favorites.remove(page.libraryKey) }
    }
    public mutating func togglePin(_ page: Page) {
        if !pins.insert(page.libraryKey).inserted { pins.remove(page.libraryKey) }
    }
    public func search(_ pages: [Page], query: String, devices: [String:String], onlyFavorites: Bool = false) -> [Page] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var hits: [(Page,Int)] = []
        for page in pages where page.group != .other {
            if onlyFavorites && !favorite(page) { continue }
            let device = devices[page.sourceID ?? ""] ?? ""
            let title = page.title.lowercased()
            let info = [device, title, page.project ?? "", page.isRemote ? "遠端" : "本機 這台 Mac",
                        page.links.map(\.url).joined(separator: " ")]
            let text = info.joined(separator: " ").lowercased()
            guard words.allSatisfy({ text.contains($0) }) else { continue }
            var score = pinned(page) ? 8 : 0
            if favorite(page) { score += 4 }
            if page.isRunning { score += 16 }
            if let word = words.first {
                if title.hasPrefix(word) { score += 24 }
                if page.links.contains(where: { String($0.port) == word }) { score += 48 }
            }
            hits.append((page,score))
        }
        return hits.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

public enum LinkCode {
    /// Encode the exact URL locally. Black modules are integer multiples of pixels with a white quiet zone.
    public static func image(_ link: PageLink) -> CGImage? {
        guard link.kind != .local, link.validRemoteLink else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.url.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let rect = output.extent.insetBy(dx: -4, dy: -4)
        let code = output.composited(over: CIImage(color: .white).cropped(to: rect))
            .transformed(by: .init(scaleX: 10, y: 10))
        return CIContext().createCGImage(code, from: code.extent)
    }
}
