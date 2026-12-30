import Foundation
import Testing
import CryptoKit
@testable import PortalCore

private let peer = Device(id: "example", name: "Second Mac", ip: "100.72.3.4", dns: "example.test.ts.net", online: true)

@Test func discoversOnlyEligibleMacs() throws {
    let data = Data("""
    {"BackendState":"Running","Self":{"ID":"s","TailscaleIPs":["100.65.0.1"]},"Peer":{
    "a":{"ID":"a","OS":"macOS","DNSName":"MAC.Test.ts.net.","Online":true,"TailscaleIPs":["100.66.0.2"]},
    "b":{"ID":"b","OS":"iOS","Online":true,"TailscaleIPs":["100.67.0.3"]},
    "c":{"ID":"c","OS":"macOS","TailscaleIPs":["192.168.1.1"]},
    "d":{"ID":"d","OS":"macOS","Expired":true,"TailscaleIPs":["100.68.0.4"]},
    "e":{"ID":"s","OS":"macOS","TailscaleIPs":["100.65.0.1"]}}}
    """.utf8)
    let map = try #require(NetworkMap.parse(data))
    #expect(map.peers.map(\.id) == ["a"])
    #expect(map.peers.first?.dns == "mac.test.ts.net")
    #expect(NetworkMap.parse(Data("{}".utf8)) == nil)
}

@Test func verifiesTheExpectedPairOnly() throws {
    let key = Curve25519.Signing.PrivateKey(), pin = key.publicKey.rawRepresentation
    let message = Message(from: "a", to: "b", kind: .list)
    let data = try Envelope.encode(message, by: key)
    #expect(Envelope.verify(data, from: "a", to: "b", pinned: pin)?.0.request == message.request)
    #expect(Envelope.verify(data, from: "b", to: "a", pinned: pin) == nil)
    #expect(Envelope.verify(data, from: "a", to: "b", pinned: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation) == nil)
    #expect(Envelope.verify(data, from: "a", to: "b", pinned: pin, now: Date().addingTimeInterval(60)) == nil)
    let old = try JSONDecoder().decode(Envelope.self, from: data)
    let changed = Envelope(payload: Data(), key: old.key, signature: old.signature)
    let altered = try JSONEncoder().encode(changed)
    #expect(Envelope.verify(altered, from: "a", to: "b", pinned: pin) == nil)
}

@Test @MainActor func noHiddenOrForwardedPages() throws {
    let listeners = [3000, 3001, 3002, 3003, 3004, 55000].map {
        Listener(port: $0, pid: 333, command: $0 == 3003 ? "ssh" : "node", project: nil, app: $0 == 3004 ? "App" : nil)
    }
    let sites = Dictionary(uniqueKeysWithValues: listeners.map { ($0.port, Site(title: "Page", icon: nil)) })
    var memory = Memory()
    memory.hidden.insert(Pages.localKey(listeners[2]))
    let service = TailAddress(url: "https://example.test.ts.net:8445/", port: 8445, isPublic: false, backendPort: 3000)
    let pages = Pages.build(addresses: [service], listeners: listeners, sites: sites, memory: memory)
    let (export, allowed) = Pairing.visible(pages, listeners: listeners)
    #expect(allowed == [3001: 333])
    #expect(export.flatMap(\.links).map(\.port) == [3001,8445])
    let remote = try SharedPage.decode(JSONEncoder().encode(export), from: peer)
    #expect(remote.allSatisfy { $0.sourceID == peer.id && $0.keys.isEmpty && $0.localPort == nil })
    #expect(Pairing.visible(remote, listeners: listeners).0.isEmpty)
    #expect(Set(pages.map(\.id)).isDisjoint(with: remote.map(\.id)))
}

@Test func rejectsUnrelatedOrMalformedAddresses() {
    let cases = [("local", "http://localhost:0/", 0), ("local", "http://localhost:123/", 456),
        ("local", "http://example.com:80/", 80), ("tailscale", "file:///tmp", 443),
        ("everyone", "https://user@example.test.ts.net/", 443), ("tailscale", "https://different.ts.net/", 443)]
    for (kind, url, port) in cases {
        let json = #"[{"title":"Test","running":true,"links":[{"kind":"\#(kind)","url":"\#(url)","port":\#(port)}]}]"#
        #expect(throws: (any Error).self) { try SharedPage.decode(Data(json.utf8), from: peer) }
    }
}

@Test func loopbackOnlyAndFramedTransfer() throws {
    #expect(Channel.make("0.0.0.0", 0, listen: true) == nil)
    let server = try #require(Channel.make("127.0.0.1", 0, listen: true))
    let client = try #require(Channel.make("127.0.0.1", server.port))
    let session = try #require(server.acceptOne())
    #expect(session.ip == "127.0.0.1")
    let data = Data("Portal".utf8)
    #expect(client.write(data))
    #expect(session.read() == data)
    #expect(client.write(data))
    #expect(session.read(maximum: 2) == nil)
    #expect(!client.write(Data()))
}
