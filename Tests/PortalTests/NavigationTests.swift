import Foundation
import Testing
@testable import PortalCore
@testable import Portal

private func demoSite(_ port: Int = 4321) throws -> Page {
    try #require(Pages.build(addresses: [], listeners: [
        Listener(port: port, pid: 123, command: "node", project: "Test", app: nil)
    ], sites: [port: Site(title: "Demo", icon: nil)], memory: Memory()).first)
}

@MainActor @Test func onePanelAcrossDevices() throws {
    let page = try demoSite()
    let data = try JSONEncoder().encode([#require(SharedPage(page))])
    let peer = Device(id: "test", name: "Mac", ip: "100.64.0.1", dns: "example.ts.net", online: true)
    let remote = try #require(try SharedPage.decode(data, from: peer).first)
    let nav = PortalNavigation()
    nav.toggle(page)
    nav.tab = .service
    nav.toggle(remote)
    #expect(nav.expanded == remote.libraryKey)
    #expect(nav.expanded != page.libraryKey)
    #expect(nav.tab == .project)
    nav.toggle(remote)
    #expect(nav.expanded == nil)
}

@MainActor @Test func filteringOrRemovingSelectionClosesPanel() throws {
    let nav = PortalNavigation()
    let first = try demoSite()
    let second = try demoSite(4322)
    nav.show(first, tab: .service)
    nav.reconcile([second.libraryKey, first.libraryKey])
    #expect(nav.expanded == first.libraryKey && nav.tab == .service)
    nav.reconcile([second.libraryKey])
    #expect(nav.expanded == nil)
    nav.visit(.services)
    #expect(nav.section == .services)
    nav.visit(.projects)
    #expect(nav.section == .projects)
    nav.show(second)
    #expect(nav.section == .sites && nav.expanded == second.libraryKey)
}

@MainActor @Test func openingWebsiteAndInspectingItAreIndependent() throws {
    let store = Store()
    let page = try demoSite()
    let link = try #require(store.mainLink(page))
    var opened: [String] = []
    store.openWebsite = { opened.append($0.absoluteString); return true }
    store.navigation.toggle(page)
    store.navigation.tab = .service
    #expect(opened.isEmpty)
    store.open(link, of: page)
    #expect(opened == ["http://localhost:4321/"])
    #expect(store.navigation.expanded == page.libraryKey && store.navigation.tab == .service)
    store.navigation.collapse()
    #expect(opened.count == 1)
}
