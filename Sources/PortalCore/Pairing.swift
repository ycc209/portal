import Foundation
import Observation
import CryptoKit

@MainActor @Observable public final class Pairing {
    nonisolated public static let port = 49273
    public private(set) var me: Device?
    public private(set) var devices: [Device] = []
    public private(set) var remote: [String: [Page]] = [:]
    public private(set) var error: String?
    public private(set) var listening = false
    public private(set) var notices: [String: String] = [:]
    private var saved: [Trust] = []
    private var invites: [String: Invitation] = [:]
    @ObservationIgnored private let file = TrustFile()
    @ObservationIgnored private var storageOK = true
    @ObservationIgnored private var server: Gate?
    @ObservationIgnored private var index: UInt32?
    @ObservationIgnored private var recent: [UUID: Date] = [:]
    @ObservationIgnored private var busy: Set<String> = []
    @ObservationIgnored private var published: [SharedPage] = []
    @ObservationIgnored private var owners: [Int: Int32] = [:]
    @ObservationIgnored private var incoming = 0
    @ObservationIgnored private var bridges: [String: Gate] = [:]
    @ObservationIgnored private var pipes: [UUID: (String, Int?, Channel, Channel)] = [:]

    // A paired connection works in both directions. One signed request per stream.
    @ObservationIgnored private var ready: [String: [(Channel,Date)]] = [:]
    @ObservationIgnored private var offered: [String: [UUID: Channel]] = [:]
    @ObservationIgnored private var preparing: [String: Int] = [:]
    @ObservationIgnored private var primary: Set<String> = []
    @ObservationIgnored private var waitingSince: [String: Date] = [:]

    public init() {
        do { saved = try file.load() }
        catch { storageOK = false; self.error = "讀不到已配對的裝置，已暫停分享。" }
    }
    private func trust(_ id: String) -> Trust? {
        saved.first { $0.owner == me?.id && $0.device.id == id }
    }
    public var paired: [Device] {
        saved.filter { $0.owner == me?.id }.map { record in
            devices.first { $0.id == record.device.id } ?? record.device
        }
    }
    public var count: Int { remote.values.reduce(0) { $0 + $1.count } }
    public func approved(_ id: String) -> Bool { trust(id) != nil }
    public func pending(_ id: String) -> Bool { invites[id] != nil }
    public func sharesLocal(_ id: String) -> Bool { trust(id)?.shareLocal == true }

    private func save(_ next: [Trust]) -> Bool {
        do { try file.save(next); saved = next; return true }
        catch { self.error = "無法儲存配對設定，已暫停分享。"; storageOK = false; stop(); return false }
    }

    public func startPairing(_ device: Device, shareLocal: Bool = false) {
        guard listening, devices.contains(device), device.online, !approved(device.id) else { return }
        invites[device.id] = Invitation(shareLocal: shareLocal)
        notices[device.id] = nil
        update()
    }
    public func cancel(_ id: String) { invites[id] = nil; notices[id] = nil }

    public func setSharing(_ id: String, enabled: Bool) {
        guard var record = trust(id) else { return }
        record.shareLocal = enabled
        if save(saved.map { $0.owner == record.owner && $0.device.id == id ? record : $0 }), !enabled {
            for pipe in pipes.values where pipe.0 == id && pipe.1 != nil { pipe.2.stop(); pipe.3.stop() }
        }
    }

    public func forget(_ id: String, notify: Bool = true) {
        guard let record = trust(id), let me else { return }
        let current = devices.first { $0.id == id }
        let iface = index
        guard save(saved.filter { $0 != record }) else { return }
        let existing = take(id)
        cancel(id); disconnect(id)
        if notify, let current, let iface, let key = record.signingKey {
            Task { _ = await Self.request(.forget, from: me, peer: current, via: iface, key: key, pin: record.peerKey, existing: existing) }
        }
    }

    public func configure(_ map: NetworkMap?) {
        guard let map, storageOK else {
            stop(); me = nil; devices = []
            if storageOK { error = nil }
            return
        }
        let iface = Channel.interface(map.me.ip)
        if me?.id != map.me.id || me?.ip != map.me.ip || index != iface { stop() }
        me = map.me; devices = map.peers
        let active = Set(remote.keys).union(ready.keys).union(offered.keys)
        for id in active where !devices.contains(where: { $0.id == id && $0.online }) { disconnect(id) }
        guard server == nil else { return }
        guard let iface, let socket = Channel.make(map.me.ip, Self.port, via: iface, listen: true) else {
            error = "無法在 Tailscale 上接收連線。請確認只有一個「入口」使用 TCP 49273。"; return
        }
        index = iface
        server = Gate(socket) { [weak self] in await self?.handle($0) }
        listening = true; error = nil
        for record in saved where record.owner == map.me.id && record.initiate == false {
            waitingSince[record.device.id] = .now
        }
        update()
    }

    static func visible(_ pages: [Page], listeners: [Listener]) -> ([SharedPage], [Int: Int32]) {
        // Do not re-export another device, forwarded SSH ports, or app/temporary/hidden rows.
        let eligible = listeners.filter { $0.command != "ssh" && $0.pid != getpid() && $0.pid > 1 && $0.app == nil }
        let live = Dictionary(eligible.map { ($0.port, $0.pid) }, uniquingKeysWith: { first, _ in first })
        let published = pages.filter { page in
            !page.isRemote && (page.group == .tailscale || (page.group == .local && page.localPort.flatMap { live[$0] } != nil))
        }.compactMap(SharedPage.init)
        let allowed = Set(published.flatMap(\.links).filter { $0.kind == .local }.map(\.port))
        return (published, live.filter { allowed.contains($0.key) })
    }

    public func publish(_ pages: [Page], listeners: [Listener]) {
        let (display, next) = Self.visible(pages, listeners: listeners)
        published = display
        for pipe in pipes.values {
            if let port = pipe.1, next[port] != owners[port] { pipe.2.stop(); pipe.3.stop() }
        }
        owners = next
    }

    public func stop() {
        server?.stop(); server = nil; listening = false; index = nil
        for gate in bridges.values { gate.stop() }
        for pipe in pipes.values { pipe.2.stop(); pipe.3.stop() }
        for id in Set(ready.keys).union(offered.keys) { dropChannels(id) }
        primary.removeAll(); waitingSince.removeAll()
        bridges.removeAll(); remote.removeAll(); invites.removeAll(); notices.removeAll()
    }

    private func disconnect(_ id: String) {
        dropChannels(id)
        remote[id] = nil
        for key in bridges.keys where key.hasPrefix("peer:\(id):") { bridges.removeValue(forKey: key)?.stop() }
        for pipe in pipes.values where pipe.0 == id { pipe.2.stop(); pipe.3.stop() }
    }

    private func dropChannels(_ id: String) {
        for item in ready.removeValue(forKey: id) ?? [] { item.0.stop() }
        for socket in (offered.removeValue(forKey: id) ?? [:]).values { socket.stop() }
        primary.remove(id); waitingSince[id] = nil
    }

    private func take(_ id: String) -> Channel? {
        while var list = ready[id], !list.isEmpty {
            let item = list.removeFirst()
            ready[id] = list
            if item.1 > .now && item.0.usable() { return item.0 }
            item.0.stop()
        }
        return nil
    }

    private func supply(_ peer: Device) {
        let id = peer.id
        guard primary.contains(id), let me, let index, let record = trust(id), let key = record.signingKey else { return }
        let n = (offered[id]?.count ?? 0) + (preparing[id] ?? 0)
        guard n < 3 else { return }
        for _ in n..<3 {
            preparing[id, default: 0] += 1
            Task {
                let response = await Self.request(.standby, from: me, peer: peer, via: index, key: key, pin: record.peerKey)
                preparing[id, default: 1] -= 1
                guard let socket = response?.2, primary.contains(id), trust(id) == record, listening else { return }
                let token = UUID()
                offered[id, default: [:]][token] = socket
                let readable = await blocking { socket.waitForMessage() }
                offered[id]?[token] = nil
                guard primary.contains(id), trust(id) == record, listening else { return }
                if readable {
                    supply(peer)
                    await handle(socket)
                }
            }
        }
    }

    private func session(_ id: String) async -> Channel? {
        if let channel = take(id) { return channel }
        if !primary.contains(id), waitingSince[id] != nil {
            for _ in 0..<30 {
                try? await Task.sleep(for: .milliseconds(75))
                guard approved(id), listening else { return nil }
                if let channel = take(id) { return channel }
            }
        }
        return nil
    }

    public func update(pairOnly: Bool = false) {
        guard let me, let index, listening else { return }
        for (id, invite) in invites where invite.deadline <= Date() {
            cancel(id); notices[id] = "配對逾時，請在兩台 Mac 重新配對。"
        }
        for peer in devices where peer.online {
            let id = peer.id
            supply(peer)
            guard !busy.contains(id) else { continue }
            if let invite = invites[id] {
                busy.insert(id)
                Task {
                    defer { busy.remove(id) }
                    let reply = await Self.request(.pair, from: me, peer: peer, via: index, key: invite.key, pin: nil)
                    guard let reply, self.me?.id == me.id, self.index == index, devices.contains(peer),
                          invites[id]?.key.rawRepresentation == invite.key.rawRepresentation,
                          invite.deadline > Date(), !approved(id) else { return }
                    let record = Trust(owner: me.id, device: peer, localKey: invite.key.rawRepresentation,
                                       peerKey: reply.1, shareLocal: invite.shareLocal, initiate: true)
                    if save(saved + [record]) {
                        cancel(id); primary.insert(id); supply(peer); busy.remove(id); update()
                    }
                }
            } else if (!pairOnly || (remote[id] == nil && ready[id]?.isEmpty == false)), let record = trust(id), let key = record.signingKey {
                busy.insert(id)
                Task {
                    defer { busy.remove(id) }
                    let existing = await session(id)
                    guard trust(id) == record, listening else { return }
                    let reply = await Self.request(.list, from: me, peer: peer, via: index, key: key, pin: record.peerKey, existing: existing)
                    guard listening, trust(id) == record, devices.contains(peer), self.index == index else { return }
                    guard let data = reply?.0.pages, let list = try? SharedPage.decode(data, from: peer) else {
                        if existing == nil, ready[id]?.isEmpty == false {
                            busy.remove(id); update(); return
                        }
                        disconnect(id); return
                    }
                    if existing == nil { primary.insert(id); supply(peer) }
                    if remote[id] != list {
                        remote[id] = list
                        for name in bridges.keys where name.hasPrefix("peer:\(id):") && !list.contains(where: { $0.id == name && $0.isRunning }) {
                            bridges.removeValue(forKey: name)?.stop()
                        }
                    }
                }
            }
        }
    }

    private static func request(_ kind: Message.Kind, from me: Device, peer: Device, via index: UInt32,
                                key: Curve25519.Signing.PrivateKey, pin: Data?, port: Int? = nil, existing: Channel? = nil) async -> (Message, Data, Channel)? {
        let msg = Message(from: me.id, to: peer.id, kind: kind, port: port)
        guard let data = try? Envelope.encode(msg, by: key) else { return nil }
        return await blocking {
            guard let socket = existing ?? Channel.make(peer.ip, Self.port, via: index), socket.write(data),
                  let reply = socket.read(), let (answer, pub) = Envelope.verify(reply, from: peer.id, to: me.id, pinned: pin),
                  answer.request == msg.request, answer.kind == .accepted else { return nil }
            if kind == .pair {
                guard let challenge = answer.challenge,
                      let ack = try? Envelope.encode(Message(from: me.id, to: peer.id, kind: .confirm, request: challenge), by: key),
                      socket.write(ack) else { return nil }
            }
            return (answer, pub, socket)
        }
    }

    private func handle(_ socket: Channel) async {
        guard incoming < 64, let me, let peer = devices.first(where: { $0.ip == socket.ip }),
              trust(peer.id) != nil || pending(peer.id) else { return }
        incoming += 1
        defer { incoming -= 1 }
        guard let bytes = await blocking({ socket.read(maximum: 8192) }), listening, self.me?.id == me.id,
              devices.contains(peer) else { return }
        let id = peer.id, record = trust(id)
        guard let (msg, sender) = Envelope.verify(bytes, from: id, to: me.id, pinned: record?.peerKey) else { return }
        recent = recent.filter { $0.value > Date() }
        guard recent.count < 4096, recent[msg.request] == nil else { return }
        recent[msg.request] = Date().addingTimeInterval(100)
        var answer = Message(from: me.id, to: id, kind: .accepted, request: msg.request)
        let signer: Curve25519.Signing.PrivateKey
        var backend: Channel?
        if msg.kind == .pair {
            answer.challenge = UUID()
            if let key = record?.signingKey { signer = key }
            else if let invite = invites[id], invite.deadline > Date() { signer = invite.key }
            else { return }
        } else {
            guard let record, let key = record.signingKey else { return }
            signer = key
            switch msg.kind {
            case .standby:
                ready[id] = (ready[id] ?? []).filter { $0.1 > .now && $0.0.usable() }
                guard (ready[id]?.count ?? 0) < 6 else { return }
            case .list:
                let list = published.filter { record.shareLocal || $0.links.first?.kind != .local }
                answer.pages = try? JSONEncoder().encode(list)
            case .open:
                guard record.shareLocal, let port = msg.port, let pid = owners[port], pipes.count < 64,
                      await Listeners.holders(of: port) == [pid], owners[port] == pid, trust(id) == record else { return }
                backend = await blocking { Channel.make("127.0.0.1", port) ?? Channel.make("::1", port) }
                guard backend != nil, await Listeners.holders(of: port) == [pid],
                      owners[port] == pid, trust(id) == record, listening else { return }
            case .forget: forget(id, notify: false)
            default: return
            }
        }
        guard let data = try? Envelope.encode(answer, by: signer), await blocking({ socket.write(data) }) else { return }
        if msg.kind == .pair, let challenge = answer.challenge {
            guard let reply = await blocking({ socket.read(maximum: 8192) }),
                  let (ack, _) = Envelope.verify(reply, from: id, to: me.id, pinned: sender),
                  ack.kind == .confirm, ack.request == challenge, listening, self.me?.id == me.id,
                  let invite = invites[id], invite.deadline > Date(), !approved(id),
                  invite.key.rawRepresentation == signer.rawRepresentation else { return }
            let pair = Trust(owner: me.id, device: peer, localKey: signer.rawRepresentation, peerKey: sender, shareLocal: invite.shareLocal, initiate: false)
            if save(saved + [pair]) { cancel(id); waitingSince[id] = .now }
        } else if msg.kind == .standby, trust(id) == record, listening {
            waitingSince[id] = .now
            ready[id, default: []].append((socket, .now.addingTimeInterval(60)))
            if remote[id] == nil && !busy.contains(id) { update() }
        } else if let backend, let port = msg.port, owners[port] != nil, trust(id) == record, listening {
            await bridge(socket, backend, peer: id, inbound: port)
        }
    }

    private func bridge(_ a: Channel, _ b: Channel, peer: String, inbound: Int?) async {
        let uid = UUID()
        pipes[uid] = (peer, inbound, a, b)
        await blocking { a.relay(b) }
        pipes[uid] = nil
    }

    public func localURL(_ page: Page) -> URL? {
        guard let id = page.sourceID, remote[id]?.contains(page) == true, page.isRunning, page.group == .local,
              let link = page.links.first, let scheme = URL(string: link.url)?.scheme else { return nil }
        if bridges[page.id] == nil {
            let preferred = link.port >= 1024 && link.port != Self.port ? link.port : 0
            guard let socket = Channel.make("127.0.0.1", preferred, listen: true) ?? Channel.make("127.0.0.1", 0, listen: true) else { return nil }
            bridges[page.id] = Gate(socket) { [weak self] client in
                guard let self, client.ip == "127.0.0.1", self.pipes.count < 64, self.listening,
                      let me = self.me, let index = self.index, let record = self.trust(id),
                      let key = record.signingKey, let peer = self.devices.first(where: { $0.id == id }),
                      self.remote[id]?.contains(where: { $0.id == page.id && $0.isRunning }) == true,
                      let reply = await Self.request(.open, from: me, peer: peer, via: index, key: key, pin: record.peerKey, port: link.port, existing: await self.session(id)),
                      self.trust(id) == record, self.bridges[page.id] != nil else { return }
                await self.bridge(client, reply.2, peer: id, inbound: nil)
            }
        }
        guard let port = bridges[page.id]?.socket.port, port > 0 else { return nil }
        return URL(string: "\(scheme)://127.0.0.1:\(port)/")
    }
}
