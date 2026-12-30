import Foundation
import Observation
import Darwin

public struct ServiceOffer: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let port: Int
    public let action: ServiceAction
    public let expires: Date
}
public struct ServiceGrant: Identifiable, Sendable {
    public var id: UUID { offer.id }
    public let offer: ServiceOffer
    public let peer: String
    public let service: UUID
}
public struct ManagementEvent: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let item: String
    public let detail: String
}

public struct ProtectedService: Identifiable, Codable, Sendable {
    public let id: UUID
    public let title: String
    public let ports: String
    var keys: Set<String>
}

@Observable @MainActor public final class ServiceCenter {
    public private(set) var services: [Service] = []
    public private(set) var grants: [ServiceGrant] = []
    public private(set) var busy: Set<UUID> = []
    public var focus: UUID?
    public var issue: String?
    public var onReminder: ((Service) -> Void)?
    public var protections: [ProtectedService] { saved.protections }
    public var profiles: [String:LaunchProfile] { saved.profiles }
    public func removeProtection(_ id: UUID) {
        guard let item = protections.first(where: { $0.id == id }) else { return }
        if edit({ $0.protections.removeAll { $0.id == id } }) { log(item.title, "取消保護") }
    }
    public func removeProfile(_ key: String) {
        let linked = services.filter { $0.profileKey == key }
        guard !linked.contains(where: { busy.contains($0.id) }), let profile = saved.profiles[key] else { return }
        if edit({ $0.profiles[key] = nil }) {
            for service in linked { revokeService(service.id) }
            log(URL(fileURLWithPath: profile.folder).lastPathComponent, "刪除啟動設定")
        }
    }
    public var events: [ManagementEvent] { saved.events }
    public var reminderMinutes: Int {
        get { saved.minutes }
        set { edit { $0.minutes = newValue }; notified.removeAll() }
    }

    private struct Saved: Codable {
        var protections: [ProtectedService] = []
        var locks: Set<String> { Set(protections.flatMap(\.keys)) }
        var profiles: [String: LaunchProfile] = [:]
        var events: [ManagementEvent] = []
        var minutes = 0
    }
    private var saved = Saved()
    private var opened: [UUID: Date] = [:]
    private var notified: Set<UUID> = []
    private let file: URL?
    private var readable = true

    public init(file: URL? = nil) {
        self.file = file
        if let file, FileManager.default.fileExists(atPath: file.path) {
            do { saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: file)) }
            catch { readable = false; issue = "無法讀取保護設定，已停用管理動作。" }
        }
    }
    @discardableResult private func edit(_ apply: (inout Saved) -> Void) -> Bool {
        guard readable else { return false }
        var next = saved
        apply(&next)
        if let file {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let data = try JSONEncoder().encode(next)
                try data.write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            } catch { issue = "無法保存管理設定，變更未生效。"; return false }
        }
        saved = next
        return true
    }
    @discardableResult public func log(_ title: String, _ detail: String) -> Bool {
        edit {
            $0.events.insert(ManagementEvent(id: UUID(), date: .now, item: title, detail: detail), at: 0)
            $0.events = Array($0.events.prefix(100))
        }
    }
    public func clearEvents() { edit { $0.events = [] } }
    public func service(_ id: UUID) -> Service? { services.first { $0.id == id } }
    public func forPage(_ page: Page) -> Service? {
        guard !page.isRemote else { return nil }
        return services.first { $0.pages.contains(page) }
    }
    public func protected(_ item: Service) -> Bool {
        !readable || !item.protectionKeys.isDisjoint(with: saved.locks)
    }
    public func protected(_ page: Page) -> Bool {
        if let item = forPage(page) { return protected(item) }
        return !readable || saved.locks.contains("site:" + page.libraryKey)
            || page.localPort.map { saved.locks.contains("port:\($0)") } == true
    }
    public func protect(_ item: Service, _ value: Bool) {
        guard service(item.id) != nil else { return }
        guard value != protected(item) else { return }
        if edit({ state in
            if value {
                state.protections.append(ProtectedService(id: UUID(), title: item.title, ports: item.portText, keys: item.protectionKeys))
            } else {
                for i in state.protections.indices { state.protections[i].keys.subtract(item.protectionKeys) }
                state.protections.removeAll { $0.keys.isEmpty }
            }
        }) {
            if value { revokeService(item.id) }
            log(item.title, value ? "已保護" : "取消保護")
        }
    }
    public func allowed(_ item: Service) -> Bool {
        service(item.id)?.restriction == nil && service(item.id) != nil && item.restriction == nil && !protected(item)
    }
    public func profile(_ item: Service) -> LaunchProfile? {
        guard let key = item.profileKey, let profile = saved.profiles[key], profile.valid(for: item) else { return nil }
        return profile
    }
    public func configure(_ item: Service, arguments: [String]?) -> Bool {
        guard let key = item.profileKey, allowed(item), item.current(), !busy.contains(item.id) else { return false }
        let profile = arguments.flatMap { LaunchProfile(item, arguments: $0) }
        if arguments != nil && profile == nil { return false }
        guard edit({ $0.profiles[key] = profile }) else { return false }
        revokeService(item.id)
        log(item.title, arguments == nil ? "刪除啟動設定" : "已確認啟動設定")
        return true
    }

    public func opened(_ page: Page, at date: Date = .now) {
        guard let id = forPage(page)?.id else { return }
        opened[id] = date; notified.remove(id)
    }
    public func lastOpen(_ item: Service) -> Date? { opened[item.id] }
    public func reminderDue(_ item: Service, now: Date = .now) -> Bool {
        guard reminderMinutes > 0, allowed(item), let last = opened[item.id] else { return false }
        return now.timeIntervalSince(last) >= Double(reminderMinutes) * 60
    }

    public func update(_ pages: [Page], listeners: [Listener], origins: [Int:ProjectOrigin], owners: PortOwners,
                       samples: [Int32:UsageSample], now: Date = .now) {
        var rows: [Service] = []
        let sites = pages.filter { !$0.isRemote && $0.group != .other && ($0.isRunning || $0.isUnresponsive) }
        let grouped = Dictionary(grouping: sites) { page in
            page.localPort.flatMap { origins[$0] }.map { "pid:\($0.pid)" } ?? "page:" + page.id
        }
        for (_, group) in grouped {
            let ports = group.compactMap(\.localPort).sorted()
            let listener = listeners.first { $0.port == ports.first }
            let origin = ports.first.flatMap { origins[$0] }
            let exe = origin.flatMap { Listeners.executablePath($0.pid) }
            let reason = Service.restriction(origin, exe, listener, owners, ports)
            let old = services.first { $0.origin == origin && $0.executable == exe && $0.ports == ports
                && $0.pages.map(\.libraryKey) == group.map(\.libraryKey) && $0.restriction == reason }
            rows.append(Service(id: old?.id ?? UUID(), pages: group, ports: ports, origin: origin,
                                sample: origin.flatMap { samples[$0.pid] }, restriction: reason, executable: exe))
        }
        services = rows.sorted { ($0.ports.first ?? 65536, $0.title) < ($1.ports.first ?? 65536, $1.title) }
        let ids = Set(services.map(\.id))
        opened = opened.filter { ids.contains($0.key) }
        notified.formIntersection(ids)
        for grant in grants where !ids.contains(grant.service) || grant.offer.expires <= now {
            revoke(grant.id, reason: "授權到期或服務已變更")
        }
        for row in services where reminderDue(row, now: now) && !notified.contains(row.id) {
            notified.insert(row.id); onReminder?(row)
        }
    }

    public func grant(_ service: Service, peer: Device, action: ServiceAction, shareLocal: Bool) {
        guard allowed(service), !busy.contains(service.id), service.pages.count == 1, let first = service.pages.first,
              let link = first.links.first, !service.needsLocal || shareLocal,
              action == .stop || profile(service) != nil else { return }
        for old in grants where old.peer == peer.id && old.service == service.id { revoke(old.id) }
        let offer = ServiceOffer(id: UUID(), title: String(first.title.prefix(160)), port: link.port, action: action,
                                 expires: Date().addingTimeInterval(1800))
        guard log(service.title, "允許 \(peer.name) \(action.label)一次，30 分鐘有效") else { return }
        grants.append(ServiceGrant(offer: offer, peer: peer.id, service: service.id))
    }
    public func offers(_ id: String, shareLocal: Bool) -> [ServiceOffer] {
        grants.compactMap { grant in
            guard grant.peer == id, grant.offer.expires > Date(), let item = service(grant.service),
                  allowed(item), !item.needsLocal || shareLocal else { return nil }
            return grant.offer
        }
    }
    public func revoke(_ id: UUID, reason: String = "已撤銷授權") {
        guard let grant = grants.first(where: { $0.id == id }) else { return }
        grants.removeAll { $0.id == id }
        log(grant.offer.title, "\(reason) · \(grant.offer.action.label) · \(grant.peer)")
    }
    func revokeService(_ id: UUID) { for grant in grants where grant.service == id { revoke(grant.id) } }
    func disconnect(_ id: String?) {
        for grant in grants where id == nil || grant.peer == id { revoke(grant.id, reason: "已斷線或分享設定變更") }
    }

    func accept(_ offerID: UUID, peer: Device, action: ServiceAction, shareLocal: Bool,
                connected: @escaping @MainActor () -> Bool) async -> ServiceResult {
        guard let grant = grants.first(where: { $0.id == offerID && $0.peer == peer.id && $0.offer.action == action }),
              let item = service(grant.service), offers(peer.id, shareLocal: shareLocal).contains(grant.offer) else {
            log(peer.name, "拒絕未授權的\(action.label)要求"); return .denied
        }
        let result = await execute(item, action: action, source: peer.name) { [self] in
            connected() && offers(peer.id, shareLocal: shareLocal).contains(grant.offer)
        }
        revoke(offerID, reason: "單次授權結束")
        return result
    }

    public func batch(_ items: [Service]) async -> [UUID:ServiceResult] {
        var results: [UUID:ServiceResult] = [:]
        for item in items where results[item.id] == nil {
            results[item.id] = await execute(item, action: .stop)
        }
        return results
    }

    public func execute(_ item: Service, action: ServiceAction, force: Bool = false, source: String = "這台 Mac",
                        permit: @escaping @MainActor () -> Bool = { true }) async -> ServiceResult {
        guard !busy.contains(item.id) else { return .busy }
        guard service(item.id) != nil else { return .changed }
        guard allowed(item), let pid = item.pid, permit() else { return .denied }
        let profile = action == .restart ? profile(item) : nil
        guard action != .restart || profile != nil else { return .invalidProfile }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        let label = "\(item.title) · \(item.portText)"
        let request = "\(source) · \(force ? "強制停止" : action.label)"
        func finish(_ result: ServiceResult) -> ServiceResult {
            log(label, "\(request) · \(result.text)"); return result
        }
        guard log(label, "\(request) · 要求執行") else { return .denied }
        guard let owners = await PortOwners.read(), owners.exact(pid, ports: item.ports),
              service(item.id) != nil else { return finish(.changed) }
        guard !Task.isCancelled, allowed(item), permit() else { return finish(.denied) }
        if let profile, !profile.valid(for: item) { return finish(.invalidProfile) }
        guard item.current() else { return finish(.changed) }
        guard kill(pid, force ? SIGKILL : SIGTERM) == 0 else { return finish(.denied) }
        // After delivery complete the approved operation even if the caller closes its window.
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(200))
            if !item.current() {
                guard let next = await PortOwners.read() else { return finish(.uncertain) }
                if item.ports.contains(where: { next.values[$0] != nil }) { return finish(.occupied) }
                if let profile { return finish(await profile.launch(item)) }
                return finish(.stopped)
            }
        }
        return finish(.stillRunning)
    }
}
