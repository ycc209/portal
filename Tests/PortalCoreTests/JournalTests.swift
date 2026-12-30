import Foundation
import Testing
@testable import PortalCore

private func site(_ port: Int = 3090, _ name: String = "Orange", hidden: Bool = false, tail: Bool = false) -> Page {
    let listener = Listener(port: port, pid: 421, command: "node", project: "Demo", app: nil)
    var memory = Memory()
    if hidden { memory.hidden.insert(Pages.localKey(listener)) }
    let address = TailAddress(url: "https://site.example.ts.net:8755/", port: 8755, isPublic: false, backendPort: port)
    return Pages.build(addresses: tail ? [address] : [], listeners: [listener],
                       sites: [port: Site(title: name, icon: nil)], memory: memory)[0]
}
private func source(_ path: String = "/Users/demo/one", pid: Int32 = 421, process: String = "node") -> ProjectOrigin {
    ProjectOrigin(process: process, parent: "launcher", started: Date(timeIntervalSince1970: Double(pid)),
                  pid: pid, folder: path, folderID: path + "-inode")
}

@MainActor @Test func historySurvivesRestartAndSeparatesRuns() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "test.sqlite")
    let oldID: UUID, project: UUID
    do {
        let db = try ProjectJournal(file: file)
        db.observe([site()], origins: [3090:source()], days: 30)
        let item = try #require(db.runs.first)
        oldID = item.id; project = item.projectID
        db.remember(Data([1,2,3]), for: site())
    }
    let db = try ProjectJournal(file: file)
    db.observe([site(3090, "Updated")], origins: [3090:source()], days: 30)
    #expect(db.runs.count == 1 && db.runs.first?.id == oldID)
    #expect(db.projects("orange").first?.title == "Updated")
    #expect(db.picture(oldID) == Data([1,2,3]))
    db.observe([], origins: [:], days: 30)
    #expect(db.active.isEmpty && db.runs.first?.ended != nil)
    db.observe([site()], origins: [3090:source(pid: 423)], days: 30)
    #expect(db.group(project).count == 2)
    #expect(db.runs.first?.id != oldID)
    #expect(db.livePage(db.runs.last!, in: [site()]) == nil)
    try db.clearPictures()
    #expect(db.picture(oldID) == nil)
    try db.clear()
    #expect(try ProjectJournal(file: file).runs.isEmpty)
}

@MainActor @Test func changedDirectoryPortAndUnknownOriginNeverAutoMerge() throws {
    let db = try ProjectJournal(file: nil)
    db.observe([site()], origins: [3090:source()], days: 30)
    let a = try #require(db.projects("").first)
    db.observe([site()], origins: [3090:source("/Users/demo/two")], days: 30)
    #expect(db.projects("").count == 2)
    #expect(db.livePage(a, in: [site()]) == nil)
    db.observe([site(3091)], origins: [3091:source()], days: 30)
    let b = try #require(db.projects("3091").first)
    #expect(db.projects("").count == 3)
    try db.merge(b.projectID, into: a.projectID)
    #expect(db.group(a.projectID).count == 2)
    db.observe([site(3200)], origins: [:], days: 30)
    db.observe([site(3200)], origins: [:], days: 30)
    #expect(db.projects("3200").count == 1)
    db.observe([], origins: [:], days: 30)
    db.observe([site(3200)], origins: [:], days: 30)
    #expect(db.projects("3200").count == 2)
}

@MainActor @Test func retentionHidingExclusionAndDeletion() throws {
    let db = try ProjectJournal(file: nil)
    db.observe([site()], origins: [3090:source()], days: 30)
    let item = try #require(db.projects("").first)
    db.remember(Data([1]), for: site())
    db.observe([site(hidden: true)], origins: [3090:source()], days: 30)
    #expect(db.hits("orange", shareLocal: true).isEmpty)
    #expect(db.picture(item.id) == nil && db.projects("").isEmpty)
    db.observe([site()], origins: [3090:source()], days: 30)
    try db.exclude(db.runs[0].projectID)
    db.observe([site()], origins: [3090:source()], days: 30)
    #expect(db.runs.isEmpty)
    try db.resetExclusions()
    db.observe([site()], origins: [3090:source()], days: 30)
    #expect(db.runs.count == 1)
    try db.expire(days: 7, now: Date().addingTimeInterval(8 * 86400))
    #expect(db.runs.isEmpty && db.active.isEmpty)
}

@MainActor @Test func onlyPermittedSummariesCrossDevices() throws {
    let db = try ProjectJournal(file: nil)
    db.observe([site(), site(3091, "Blue", tail: true), site(3092, "SSH")],
               origins: [3090:source(), 3091:source(), 3092:source(process:"ssh")], days: 30)
    #expect(db.hits("", shareLocal: true).isEmpty)
    #expect(db.hits("orange", shareLocal: false).isEmpty)
    #expect(db.hits("ORANGE 3090", shareLocal: true).count == 1)
    #expect(db.hits("SSH", shareLocal: true).isEmpty)
    #expect(db.hits("3091", shareLocal: false).isEmpty)
    #expect(db.hits("Users", shareLocal: true).isEmpty)
    let hits = db.hits("Blue", shareLocal: false)
    #expect(hits.first?.ports == [8755])
    let data = try JSONEncoder().encode(hits)
    let records = try #require(JSONSerialization.jsonObject(with: data) as? [[String:Any]])
    #expect(Set(records[0].keys) == ["id","title","ports","lastSeen"])
    let old = Data(#"{"owner":"me","device":{"id":"test","name":"Mini","ip":"100.65.0.1","dns":"example.ts.net","online":true},"localKey":"","peerKey":"","shareLocal":true}"#.utf8)
    #expect(try JSONDecoder().decode(Trust.self, from: old).shareHistory == nil)
}

@Test func gitWorktreeAndSafeLinks() throws {
    #expect(GitInfo.cleanURL("git@github.com:owner/portal.git") == "https://github.com/owner/portal")
    #expect(GitInfo.cleanURL("https://user:token@github.com/owner/portal.git?secret=1#other") == "https://github.com/owner/portal")
    #expect(GitInfo.cleanURL("file:///private/project") == nil)
    #expect(GitInfo.cleanURL("https://github.com.example.org/team/project") == nil)
    #expect(GitInfo.cleanURL("https://github.com/team/../secret") == nil)
    let tmp = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let root = tmp.appending(path:"checkout", directoryHint: .isDirectory)
    let control = tmp.appending(path:"common/worktrees/feature", directoryHint: .isDirectory)
    for folder in [root,control] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    #expect(GitInfo.inspect(root.path) == nil)
    try "gitdir: ../common/worktrees/feature".write(to: root.appending(path:".git"), atomically:true, encoding:.utf8)
    try "ref: refs/heads/demo/task".write(to: control.appending(path:"HEAD"), atomically:true, encoding:.utf8)
    try "../..".write(to: control.appending(path:"commondir"), atomically:true, encoding:.utf8)
    try "[remote \"origin\"]\n url = git@github.com:owner/app.git\n".write(to: tmp.appending(path:"common/config"), atomically:true, encoding:.utf8)
    let git = try #require(GitInfo.inspect(root.path))
    #expect(git.branch == "demo/task" && git.repository == "https://github.com/owner/app")
    let id = try #require(ProjectOrigin.directoryID(root.path))
    let origin = ProjectOrigin(process:"node", pid:421, folder:root.path, folderID:id)
    #expect(origin.validFolder != nil)
    try FileManager.default.moveItem(at:root,to:tmp.appending(path:"moved"))
    try FileManager.default.createDirectory(at:root, withIntermediateDirectories:true)
    #expect(origin.validFolder == nil)
}

import CryptoKit

@MainActor @Test func signedHistoryRequestHonorsGrantAndRevocation() throws {
    let db = try ProjectJournal(file: nil)
    db.observe([site()], origins: [3090:source()], days: 30)
    let peer = Device(id:"one", name:"First", ip:"127.0.0.1", dns:"first.ts.net", online:true)
    let sender = Curve25519.Signing.PrivateKey(), receiver = Curve25519.Signing.PrivateKey()
    var trust = Trust(owner:"two", device:peer, localKey:receiver.rawRepresentation,
                      peerKey:sender.publicKey.rawRepresentation, shareLocal:true)
    let listener = try #require(Channel.make("127.0.0.1", 0, listen:true))
    let client = try #require(Channel.make("127.0.0.1", listener.port))
    let server = try #require(listener.acceptOne())
    let request = Message(from:peer.id, to:trust.owner, kind:.history, query:"Orange")
    let encoded = try Envelope.encode(request, by:sender)
    #expect(client.write(encoded))
    let data = try #require(server.read())
    let decoded = try #require(Envelope.verify(data, from:peer.id, to:trust.owner, pinned:trust.peerKey)?.0)
    let provider: (String, Bool) -> [HistoryHit] = { db.hits($0, shareLocal:$1) }
    #expect(Pairing.historyReply(decoded, record:trust, provider:provider) == nil)
    trust.shareHistory = true
    let payload = try #require(Pairing.historyReply(decoded, record:trust, provider:provider))
    let answer = Message(from:trust.owner, to:peer.id, kind:.accepted, request:decoded.request, pages:payload)
    let response = try Envelope.encode(answer, by:receiver)
    #expect(server.write(response))
    let bytes = try #require(client.read())
    let verified = try #require(Envelope.verify(bytes, from:trust.owner, to:peer.id, pinned:receiver.publicKey.rawRepresentation)?.0)
    let result = try JSONDecoder().decode([HistoryHit].self, from: #require(verified.pages))
    #expect(verified.request == request.request && result.first?.title == "Orange")
    trust.shareLocal = false
    let restricted = try #require(Pairing.historyReply(decoded, record:trust, provider:provider))
    #expect(try JSONDecoder().decode([HistoryHit].self, from: restricted).isEmpty)
    trust.shareHistory = false
    #expect(Pairing.historyReply(decoded, record:trust, provider:provider) == nil)
    db.purgeHidden(Set(site().keys))
    #expect(db.runs.isEmpty)
}

@MainActor @Test func delayedProbeDoesNotSplitAForwardedWebsite() throws {
    let db = try ProjectJournal(file: nil)
    let start = Date(timeIntervalSince1970: 1000)
    let ssh = ProjectOrigin(process: "ssh", started: start, pid: 123)
    db.observe([site()], origins: [3090:ssh], days: 30)
    let first = try #require(db.runs.first)
    db.observe([], origins: [3090:ssh], days: 30)
    #expect(db.livePage(first, in: [site()]) == nil && db.runs.first?.ended == nil)
    db.observe([site()], origins: [3090:ssh], days: 30)
    #expect(db.runs.count == 1 && db.active[site().id] == first.id)
    let reused = ProjectOrigin(process: "ssh", started: start.addingTimeInterval(10), pid: 123)
    db.observe([], origins: [3090:reused], days: 30)
    #expect(db.runs.first?.ended != nil)
    db.observe([site()], origins: [3090:reused], days: 30)
    #expect(db.projects("").count == 2)
}
