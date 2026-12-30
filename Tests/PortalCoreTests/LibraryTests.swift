import Testing
import Foundation
import CoreImage
import Vision
@testable import PortalCore

private func sample(_ port: Int = 3210, project: String = "Demo", app: String? = nil) -> Page {
    Pages.build(addresses: [], listeners: [Listener(port: port, pid: 123, command: "node", project: project, app: app)],
        sites: [port: Site(title: "測試網站", icon: nil)], memory: Memory())[0]
}
private func fromPeer(_ id: String, _ page: Page) throws -> Page {
    let data = try JSONEncoder().encode([SharedPage(page)!])
    return try SharedPage.decode(data, from: Device(id: id, name: "Remote", ip: "100.64.0.1", dns: "example.ts.net", online: true))[0]
}

@Test func independentStarsAndPins() throws {
    var library = Library()
    let local = sample(), peer = try fromPeer("a", local), peer2 = try fromPeer("b", local)
    library.toggleFavorite(local)
    library.togglePin(peer)
    let restored = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    #expect(restored.favorite(local))
    #expect(!restored.favorite(sample(project: "Another")))
    #expect(!restored.pinned(local))
    #expect(!restored.favorite(peer))
    #expect(restored.pinned(peer))
    #expect(!restored.pinned(peer2))
    library.togglePin(peer); library.toggleFavorite(local)
    #expect(library == Library())
}
@Test func searchesAcrossDevicesByProjectAndPort() throws {
    var lib = Library()
    let local = sample(), second = try fromPeer("b", local)
    let list = [local, second, sample(50123), sample(7000, app: "Other")]
    let devices = ["b":"Office Mini"]
    #expect(lib.search(list, query: "miNI dEmo 3210", devices: devices) == [second])
    #expect(lib.search(list, query: "測試 localhost", devices: devices) == [local,second])
    lib.togglePin(second)
    #expect(lib.search(list, query: "", devices: devices) == [second,local])
    lib.toggleFavorite(local)
    #expect(lib.search(list, query: "", devices: devices, onlyFavorites: true) == [local])
}
@Test func noCodeForLoopback() throws {
    let page = sample()
    #expect(page.scannable.isEmpty)
    #expect(LinkCode.image(page.links[0]) == nil)
    #expect(try fromPeer("b",page).scannable.isEmpty)
}
@Test func exactQRCodeRoundTrip() throws {
    for kind: PageLink.Kind in [.tailscale, .everyone] {
        let link = PageLink(kind: kind, url:"https://example.test.ts.net:8443/subfolder/?lang=zh",port:8443)
        let image = try #require(LinkCode.image(link))
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        #expect(request.results?.first?.payloadStringValue == link.url)
    }
}
