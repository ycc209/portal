import Foundation
import Testing
import CryptoKit
@testable import PortalCore

/// Only tests with Node installed run the integration fixtures. They listen on ephemeral loopback
/// ports, never register with the installed app, and exit on their own even after a failed test.
private let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }

@MainActor private final class Fixture {
    let process = Process()
    let dir: URL
    var ports: [Int] = []
    var pid: Int32 { process.processIdentifier }
    init(count: Int = 1) async throws {
        let path = try #require(node)
        dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: ".build/management-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = """
        const http = require('http'), fs = require('fs');
        const ports = fs.existsSync('ports') ? JSON.parse(fs.readFileSync('ports')) : Array(\(count)).fill(0);
        let left = ports.length;
        ports.forEach((port,i) => {
          const server = http.createServer((req,res)=>{
            if (fs.existsSync('silent')) return;
            res.setHeader('Content-Type','text/html');
            res.end('<html><title>Portal temporary test</title></html>');
          });
          server.listen(port, '127.0.0.1', () => {
            ports[i] = server.address().port;
            if (--left === 0) fs.writeFileSync('ports',JSON.stringify(ports));
          });
        });
        setInterval(() => { if (!fs.existsSync('server.cjs')) process.exit(0) }, 100);
        setTimeout(() => process.exit(0), 60000);
        """
        try script.write(to: dir.appending(path: "server.cjs"), atomically: true, encoding: .utf8)
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = dir
        process.arguments = ["server.cjs"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        for _ in 0..<70 {
            if let data = try? Data(contentsOf: dir.appending(path: "ports")), let list = try? JSONDecoder().decode([Int].self, from: data) {
                ports = list; return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CocoaError(.fileReadUnknown)
    }
    func cleanup() {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: dir)
    }
    func load(_ center: ServiceCenter, others: [Fixture] = [], now: Date = .now) async throws {
        let fixtures = [self] + others
        var listeners: [Listener] = [], origins: [Int:ProjectOrigin] = [:], pages: [Page] = []
        for fixture in fixtures {
            for port in fixture.ports {
                let listener = Listener(port: port, pid: fixture.pid, command: "node", project: "Portal Test", app: nil)
                let link = PageLink(kind: .local, url: "http://localhost:\(port)/", port: port)
                pages.append(Page(id: "port:\(port)", title: "Fixture", project: "Portal Test", group: .local, note: nil,
                                  links: [link], isRunning: true, localPort: port, keys: [Pages.localKey(listener)]))
                listeners.append(listener)
                let observation = try #require(ProjectOrigin.capture(listener))
                origins[port] = observation
            }
        }
        let owners = try #require(await PortOwners.read())
        let samples = await UsageSample.read(Set(listeners.map(\.pid)))
        center.update(pages, listeners: listeners, origins: origins, owners: owners, samples: samples, now: now)
    }
}

@Test func checksAllPortsAndOwners() {
    let sample = PortOwners("p50\nn127.0.0.1:3010\nn127.0.0.1:3020\np51\nn*:4000\np52\nn*:4000")
    #expect(sample.exact(50, ports: [3010,3020]))
    #expect(!sample.exact(50, ports: [3010]))
    #expect(!sample.exact(51, ports: [4000]))
    #expect(!sample.exact(53, ports: [3010]))
}

@MainActor @Test(.enabled(if: node != nil)) func measureGroupProtectAndBatch() async throws {
    let a = try await Fixture(count:2)
    defer { a.cleanup() }
    let b = try await Fixture()
    defer { b.cleanup() }
    let file = a.dir.appending(path:"state/management.json")
    let center = ServiceCenter(file: file)
    try await a.load(center, others:[b])
    let first = try #require(center.services.first { $0.pid == a.pid })
    let second = try #require(center.services.first { $0.pid == b.pid })
    #expect(center.services.count == 2)
    #expect(first.ports.count == 2 && first.pages.count == 2)
    #expect((first.sample?.residentBytes ?? 0) > 0 && first.sample?.cpu != nil && first.origin?.started != nil)
    #expect(center.allowed(first))
    center.protect(first, true)
    #expect(center.protected(first.pages[1]) && !center.allowed(first))
    #expect(ServiceCenter(file: file).protected(first))
    let results = await center.batch([first,second,second])
    #expect(results.count == 2 && results[first.id] == .denied && results[second.id] == .stopped)
    #expect(a.process.isRunning && !b.process.isRunning)
    center.protect(first, false)
    #expect(await center.execute(first, action:.stop) == .stopped)
    #expect(!a.process.isRunning)
}

@MainActor @Test(.enabled(if: node != nil)) func verifiedRestartAndChangedOwner() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let center = ServiceCenter()
    try await fixture.load(center)
    let service = try #require(center.services.first)
    #expect(await center.execute(service, action:.restart) == .invalidProfile)
    #expect(fixture.process.isRunning)
    #expect(center.configure(service, arguments: ["server.cjs"]))
    #expect(await center.execute(service, action:.restart) == .restarted)
    let port = try #require(fixture.ports.first)
    let holders = try #require(await Listeners.holders(of: port))
    #expect(holders.count == 1 && !holders.contains(fixture.pid))
    #expect(await center.execute(service, action:.stop) == .changed)
    #expect(await Listeners.holders(of: port) == holders)
    try FileManager.default.removeItem(at: fixture.dir.appending(path: "server.cjs"))
    for _ in 0..<20 {
        if await Listeners.holders(of: port)?.isEmpty == true { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(await Listeners.holders(of: port)?.isEmpty == true)
}

@MainActor @Test(.enabled(if: node != nil)) func failedLaunchAndNoAutomaticStop() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let center = ServiceCenter()
    try await fixture.load(center)
    let service = try #require(center.services.first)
    var count = 0
    center.reminderMinutes = 30
    center.onReminder = { _ in count += 1 }
    let later = Date().addingTimeInterval(2000)
    #expect(!center.reminderDue(service, now:later))
    center.opened(service.pages[0])
    try await fixture.load(center, now:later)
    try await fixture.load(center, now:later)
    #expect(count == 1 && fixture.process.isRunning)
    #expect(center.configure(service, arguments: ["missing-script.cjs"]))
    #expect(await center.execute(service, action:.restart) == .launchFailed)
}

@MainActor @Test(.enabled(if: node != nil)) func scopedSingleUseRemoteAndRevocation() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let center = ServiceCenter()
    try await fixture.load(center)
    let service = try #require(center.services.first)
    let peer = Device(id:"a",name:"Test",ip:"127.0.0.1",dns:"local.ts.net",online:true)
    let other = Device(id:"b",name:"Other",ip:"127.0.0.1",dns:"other.ts.net",online:true)
    center.grant(service, peer:peer, action:.stop, shareLocal:false)
    #expect(center.grants.isEmpty)
    center.grant(service, peer:peer, action:.stop, shareLocal:true)
    let first = try #require(center.offers(peer.id, shareLocal:true).first)
    #expect(await center.accept(first.id, peer:other, action:.stop, shareLocal:true) { true } == .denied)
    #expect(await center.accept(first.id, peer:peer, action:.restart, shareLocal:true) { true } == .denied)
    center.disconnect(peer.id)
    #expect(await center.accept(first.id, peer:peer, action:.stop, shareLocal:true) { true } == .denied)
    center.grant(service, peer:peer, action:.stop, shareLocal:true)
    let second = try #require(center.grants.first)
    var calls = 0
    let result = await center.accept(second.id, peer:peer, action:.stop, shareLocal:true) {
        calls += 1
        if calls == 2 { center.revoke(second.id) }
        return true
    }
    #expect(result == .denied && fixture.process.isRunning)
    center.grant(service, peer:peer, action:.stop, shareLocal:true)
    let third = try #require(center.grants.first)
    #expect(await center.accept(third.id, peer:peer, action:.stop, shareLocal:true) { false } == .denied)
    #expect(fixture.process.isRunning)
    center.grant(service, peer:peer, action:.stop, shareLocal:true)
    let ticket = try #require(center.grants.first)
    let key = Curve25519.Signing.PrivateKey()
    let message = Message(from:peer.id, to:"local", kind:.control, ticket:ticket.id, operation:.stop)
    let bytes = try Envelope.encode(message, by:key)
    let decoded = try #require(Envelope.verify(bytes, from:peer.id, to:"local", pinned:key.publicKey.rawRepresentation)?.0)
    #expect(await center.accept(decoded.ticket!, peer:peer, action:decoded.operation!, shareLocal:true) { true } == .stopped)
    #expect(await center.accept(ticket.id, peer:peer, action:.stop, shareLocal:true) { true } == .denied)
    #expect(!fixture.process.isRunning && !center.events.isEmpty)
}

@MainActor @Test(.enabled(if: node != nil)) func siteTimeoutThenRecoveryOnSameProcess() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let port = try #require(fixture.ports.first)
    let flag = fixture.dir.appending(path: "silent")
    #expect(await SiteReader.responds(port: port, secure: false))
    try Data().write(to: flag)
    #expect(await !SiteReader.responds(port: port, secure: false, timeout: 0.6))
    #expect(fixture.process.isRunning)
    try FileManager.default.removeItem(at: flag)
    let recovered = await SiteReader.inspect(port: port, isApp: false, known: true)
    #expect(recovered.responded && recovered.site?.title == "Portal temporary test")
}
