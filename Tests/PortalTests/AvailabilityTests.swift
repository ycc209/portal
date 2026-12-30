import Foundation
import Testing
@testable import PortalCore
@testable import Portal

private let web = Listener(port: 3210, pid: 123, command: "node", project: "Demo", app: nil)
private let original = ProjectOrigin(process: "node", started: Date(timeIntervalSince1970: 100), pid: 123)
private let home = Site(title: "Home", icon: nil)

@MainActor @Test func restoresOnlyTheSameSite() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "journal.sqlite")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let pages = Pages.build(addresses: [], listeners: [web], sites: [3210:home], memory: Memory())
    do {
        let db = try ProjectJournal(file: file)
        db.observe(pages, origins: [3210:original], days: 30)
        db.observe([], origins: [:], days: 30)
    }
    let db = try ProjectJournal(file: file)
    #expect(db.lastSite(web, origin: original) == "Home")
    var next = original
    next.started = Date()
    #expect(db.lastSite(web, origin: next) == nil)
    next = original
    next.pid = 999
    #expect(db.lastSite(web, origin: next) == nil)
    #expect(db.lastSite(web, origin: nil) == nil)
    try db.clear()
    #expect(db.lastSite(web, origin: original) == nil)
}

@MainActor @Test func retryKeepsTheSameRowAndClearsStatus() throws {
    var probe = Store.Probe(listener: web, started: original.started)
    let now = Date()
    probe.finish(site: nil, responded: false, previousTitle: nil, served: false, now: now)
    #expect(!probe.stalled && probe.site == nil)
    probe.finish(site: nil, responded: false, previousTitle: "Home", served: false, now: now)
    #expect(probe.stalled && probe.site?.title == "Home")
    #expect(probe.nextTry == now.addingTimeInterval(10))
    let stalled = try #require(Pages.build(addresses: [], listeners: [web], sites: [3210:home], memory: Memory(), unresponsive: [3210]).first)
    #expect(stalled.isUnresponsive && !stalled.isRunning)
    let store = Store()
    var launches = 0
    store.openWebsite = { _ in launches += 1; return true }
    store.open(stalled.links[0], of: stalled)
    #expect(launches == 0)
    store.navigation.toggle(stalled)
    probe.finish(site: home, responded: true, previousTitle: nil, served: false, now: now)
    #expect(!probe.stalled && probe.nextTry == now.addingTimeInterval(30))
    let restored = try #require(Pages.build(addresses: [], listeners: [web], sites: [3210:home], memory: Memory()).first)
    store.navigation.reconcile([restored.libraryKey])
    #expect(store.navigation.expanded == restored.libraryKey && restored.isRunning)
    probe.finish(site: nil, responded: false, previousTitle: nil, served: false, now: now)
    #expect(probe.stalled && probe.site?.title == "Home")
    probe.finish(site: nil, responded: true, previousTitle: nil, served: false, now: now)
    #expect(!probe.stalled && probe.site == nil)
}

@MainActor @Test func unresponsiveServiceKeepsMetricsButNotForwarding() throws {
    let pages = Pages.build(addresses: [], listeners: [web], sites: [3210:home], memory: Memory(), unresponsive: [3210])
    let manager = ServiceCenter(file: nil)
    manager.update(pages, listeners: [web], origins: [3210:original], owners: PortOwners(""), samples: [:])
    #expect(manager.forPage(pages[0])?.origin?.pid == original.pid)
    let (published, allowed) = Pairing.visible(pages, listeners: [web])
    #expect(allowed.isEmpty)
    let peer = Device(id: "demo", name: "Mini", ip: "100.64.0.1", dns: "demo.ts.net", online: true)
    let row = try #require(try SharedPage.decode(JSONEncoder().encode(published), from: peer).first)
    #expect(row.isUnresponsive && !row.isRunning && row.isRemote)
    var memory = Memory()
    memory.hidden.insert(Pages.localKey(web))
    let hidden = Pages.build(addresses: [], listeners: [web], sites: [3210:home], memory: memory, unresponsive: [3210])
    #expect(Pairing.visible(hidden, listeners: [web]).0.isEmpty)
}

@Test func distinguishesMissingBackendFromTimeout() throws {
    let address = TailAddress(url: "https://demo.ts.net:8447/", port: 8447, isPublic: false, backendPort: 3210)
    let stalled = try #require(Pages.build(addresses: [address], listeners: [web], sites: [:], memory: Memory(), unresponsive: [3210]).first)
    let stopped = try #require(Pages.build(addresses: [address], listeners: [], sites: [:], memory: Memory(), unresponsive: [3210]).first)
    #expect(!stalled.isRunning && stalled.isUnresponsive)
    #expect(!stopped.isRunning && !stopped.isUnresponsive)
    #expect(Pages.build(addresses: [], listeners: [web], sites: [:], memory: Memory(), unresponsive: [3210]).isEmpty)
}
