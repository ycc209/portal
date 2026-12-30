import AppKit
import Testing
@testable import PortalCore
@testable import Portal

@MainActor @Test func copyUsesOriginalURL() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let page = try #require(Pages.build(addresses: [], listeners: [Listener(port: 4321, pid: 123, command: "node", project: "Test", app: nil)],
        sites: [4321: Site(title: "Demo", icon: nil)], memory: Memory()).first)
    let store = Store()
    #expect(store.copyPage(page, to: board))
    #expect(board.string(forType: .string) == "http://localhost:4321/")
}

@MainActor @Test func rejectsOfflinePeerAndSkipsPreview() async throws {
    let page = try #require(Pages.build(addresses: [], listeners: [Listener(port: 4321, pid: 123, command: "node", project: "Test", app: nil)],
        sites: [4321: Site(title: "Demo", icon: nil)], memory: Memory()).first)
    let shared = try #require(SharedPage(page))
    let data = try JSONEncoder().encode([shared])
    let peer = Device(id: "test", name: "Removed", ip: "100.64.0.1", dns: "example.ts.net", online: true)
    let remote = try #require(try SharedPage.decode(data, from: peer).first)
    let store = Store()
    #expect(store.resolved(remote) == nil)
    let image = await store.previews.image(remote, store: store)
    #expect(image == nil)
}
