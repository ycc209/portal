import Foundation
import CryptoKit
import Observation

public struct ProjectRun: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var projectID: UUID
    public var title: String
    public var aliases: [String]
    public var project: String?
    public var ports: [Int]
    public var origin: ProjectOrigin?
    public let firstSeen: Date
    public var lastSeen: Date
    public var ended: Date?
    public var captured: Date?
    var identity: String
    var keys: Set<String>
    var networkPorts: [Int]
    var mayShareLocal: Bool
    var localPort: Int?
    var pageID: String
    var libraryKey: String

    public func matches(_ query: String) -> Bool {
        let fields = [title, project, origin?.folder, origin?.git?.branch, origin?.git?.repository, origin?.process, origin?.parent]
        let search = (fields.compactMap { $0 } + aliases + ports.map(String.init)).joined(separator: " ").lowercased()
        return query.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { search.contains($0) }
    }
}

/// A separate wire type prevents paths, process details, aliases or preview data being exported.
public struct HistoryHit: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let ports: [Int]
    public let lastSeen: Date
    var valid: Bool { !title.isEmpty && title.utf8.count <= 512 && !ports.isEmpty && ports.count <= 64 && ports.allSatisfy { (1...65535).contains($0) } }
}

@MainActor @Observable public final class ProjectJournal {
    @ObservationIgnored private let db: JournalDB
    @ObservationIgnored private var excluded: Set<String>
    @ObservationIgnored private var lastFlush = Date.distantPast
    @ObservationIgnored private var lastSweep = Date.distantPast
    public private(set) var runs: [ProjectRun]
    public private(set) var active: [String: UUID] = [:]
    public private(set) var failed = false
    public private(set) var revision = 0
    public var exclusionCount: Int { _ = revision; return excluded.count }
    public init(file: URL?) throws {
        db = try JournalDB(file: file)
        excluded = try db.excluded()
        runs = try db.load().sorted { $0.lastSeen > $1.lastSeen }
        // A slow probe in an earlier build could split observations of the very same listener.
        // Preserve both observations, only group when the exact address and process match.
        var known: [String: UUID] = [:]
        for i in runs.indices {
            guard let source = runs[i].origin, let started = source.started else { continue }
            let key = "\(runs[i].identity):\(source.pid):\(started.timeIntervalSince1970.bitPattern)"
            if let project = known[key], runs[i].projectID != project {
                runs[i].projectID = project
                try db.save(runs[i])
            } else { known[key] = runs[i].projectID }
        }
    }
    private static func digest(_ text: String) -> String {
        Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }
    private static func identity(_ page: Page, _ origin: ProjectOrigin?) -> String {
        if let folder = origin?.folder, let key = origin?.folderID, let port = page.localPort {
            return digest("folder:\(folder.utf8.count):\(folder):\(key):\(port)")
        }
        return digest("address:" + page.libraryKey)
    }

    public func purgeHidden(_ keys: Set<String>) {
        let hidden = Set(keys.map(Self.digest))
        let privateIDs = Set(runs.filter { !$0.keys.isDisjoint(with: hidden) }.map(\.projectID))
        guard !privateIDs.isEmpty else { return }
        let affected = runs.filter { privateIDs.contains($0.projectID) }
        do {
            try db.transaction { for run in affected { try db.remove(run) } }
            let ids = Set(affected.map(\.id))
            runs.removeAll { ids.contains($0.id) }
            active = active.filter { !ids.contains($0.value) }
        } catch { failed = true; runs = []; active = [:] }
    }

    /// A missing process is an observation, not proof that someone stopped the site.
    public func observe(_ pages: [Page], origins: [Int: ProjectOrigin], days: Int, hiddenKeys: Set<String> = [], now: Date = .now) {
        guard !failed else { return }
        let hidden = hiddenKeys.union(pages.filter { $0.note == .hidden }.flatMap(\.keys))
        if !hidden.isEmpty { purgeHidden(hidden) }
        guard !failed else { return }
        do {
            if now.timeIntervalSince(lastSweep) >= 300 {
                try expire(days: max(1, days), now: now)
                lastSweep = now
            }
            try db.transaction {
                var current: [String: UUID] = [:]
                let flush = now.timeIntervalSince(lastFlush) >= 60
                for page in pages where !page.isRemote && page.group != .other && page.isRunning {
                    guard hiddenKeys.isDisjoint(with: page.keys) else { continue }
                    let source = page.localPort.flatMap { origins[$0] }
                    let identity = Self.identity(page, source)
                    guard !excluded.contains(identity) else { continue }
                    let keys = Set(page.keys.map(Self.digest))
                    let previous = runs.first { $0.identity == identity }
                    let sameProcess = source?.started != nil && previous?.origin?.started == source?.started && source?.pid == previous?.origin?.pid
                    let sameObservation = source?.started == nil && previous?.origin?.started == nil && active[page.id] == previous?.id && previous != nil
                    let continuing = previous?.ended == nil && (sameProcess || sameObservation)
                    // Without directory evidence a different process needs explicit confirmation to merge.
                    let project = (continuing || sameProcess || source?.folderID != nil) ? previous?.projectID : nil
                    var run = continuing ? previous! : ProjectRun(id: UUID(), projectID: project ?? UUID(), title: page.title,
                        aliases: [], project: page.project, ports: [], origin: source, firstSeen: now, lastSeen: now,
                        identity: identity, keys: keys, networkPorts: [], mayShareLocal: false, localPort: page.localPort,
                        pageID: page.id, libraryKey: Self.digest(page.libraryKey))
                    if run.title != page.title {
                        run.aliases = Array(([run.title] + run.aliases.filter { $0 != run.title }).prefix(16))
                        run.title = page.title
                    }
                    run.keys.formUnion(keys)
                    run.origin = source
                    run.project = page.project
                    run.pageID = page.id
                    run.libraryKey = Self.digest(page.libraryKey)
                    run.ports = page.links.map(\.port)
                    run.networkPorts = page.links.filter { $0.kind != .local }.map(\.port)
                    run.mayShareLocal = page.group == .local && source != nil && source?.process != "ssh"
                    current[page.id] = run.id
                    if flush || run != previous {
                        run.lastSeen = now
                        try db.save(run)
                        if let i = runs.firstIndex(where: { $0.id == run.id }) { runs[i] = run }
                        else { runs.insert(run, at: 0) }
                    }
                }
                let present = Set(current.values)
                let visiblePorts = Set(pages.compactMap(\.localPort))
                for i in runs.indices where runs[i].ended == nil && !present.contains(runs[i].id) {
                    // On startup and refresh a listener is visible before HTML and its icon arrive.
                    // Never mark an unverified address live, but keep its run open while its owner is unchanged.
                    if let port = runs[i].localPort, !visiblePorts.contains(port),
                       let origin = origins[port], let previous = runs[i].origin,
                       origin.started != nil, origin.started == previous.started, origin.pid == previous.pid,
                       origin.folderID == previous.folderID { continue }
                    runs[i].ended = now
                    try db.save(runs[i])
                }
                if flush { lastFlush = now }
                if active != current { active = current }
            }
        } catch { failed = true; active = [:]; runs = [] }
    }

    public func group(_ project: UUID) -> [ProjectRun] {
        runs.filter { $0.projectID == project }.sorted { $0.lastSeen > $1.lastSeen }
    }

    public func projects(_ query: String) -> [ProjectRun] {
        var found = Set<UUID>()
        return runs.filter { $0.matches(query) }.sorted {
            let a = active[$0.pageID] == $0.id, b = active[$1.pageID] == $1.id
            if a != b { return a }
            if $0.lastSeen != $1.lastSeen { return $0.lastSeen > $1.lastSeen }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }.filter { found.insert($0.projectID).inserted }
    }

    /// A port alone does not identify a site after a relaunch or a PID reuse.
    public func lastSite(_ listener: Listener, origin: ProjectOrigin?) -> String? {
        guard let origin, let start = origin.started, origin.pid == listener.pid else { return nil }
        let key = Self.digest(Pages.localKey(listener))
        return runs.first {
            $0.localPort == listener.port && $0.keys.contains(key) &&
            $0.origin?.pid == origin.pid && $0.origin?.started == start &&
            $0.origin?.process == origin.process && $0.origin?.folderID == origin.folderID
        }?.title
    }

    public func livePage(_ run: ProjectRun, in pages: [Page]) -> Page? {
        guard active[run.pageID] == run.id else { return nil }
        return pages.first { $0.id == run.pageID && $0.isRunning && $0.group != .other && !$0.isRemote && Self.digest($0.libraryKey) == run.libraryKey }
    }

    public func hits(_ query: String, shareLocal: Bool) -> [HistoryHit] {
        guard !failed, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        var results: [HistoryHit] = [], seen = Set<UUID>()
        for run in runs.sorted(by: { $0.lastSeen > $1.lastSeen }) {
            let ports = shareLocal && run.mayShareLocal ? run.ports : run.networkPorts
            let title = run.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ports.isEmpty, !title.contains("/"), !title.contains("\\"), !title.contains("://"),
                  !title.contains("@"), !title.contains("?"), !title.contains("\n") else { continue }
            let text = ([title.lowercased()] + ports.map(String.init)).joined(separator: " ")
            let hit = HistoryHit(id: run.projectID, title: title, ports: ports, lastSeen: run.lastSeen)
            if hit.valid, terms.allSatisfy({ text.contains($0) }), seen.insert(run.projectID).inserted { results.append(hit) }
            if results.count == 50 { break }
        }
        return results
    }

    public func remember(_ data: Data, for page: Page, now: Date = .now) {
        guard !failed, !page.isRemote, page.group != .other, let id = active[page.id],
              let i = runs.firstIndex(where: { $0.id == id }), livePage(runs[i], in: [page]) != nil else { return }
        do {
            try db.transaction {
                try db.execute("INSERT OR REPLACE INTO previews VALUES (?, ?)", key: id.uuidString, data: data)
                runs[i].captured = now
                try db.save(runs[i])
            }
        } catch { failed = true }
    }
    public func picture(_ id: UUID) -> Data? { try? db.image(id) }
    public func clearPictures() throws {
        try db.transaction {
            try db.execute("DELETE FROM previews")
            for i in runs.indices where runs[i].captured != nil {
                runs[i].captured = nil; try db.save(runs[i])
            }
        }
    }
    public func expire(days: Int, now: Date = .now) throws {
        let cutoff = now.addingTimeInterval(-Double(days) * 86400)
        let expired = runs.filter { $0.lastSeen < cutoff }
        try db.transaction { for row in expired { try db.remove(row) } }
        runs.removeAll { $0.lastSeen < cutoff }
        active = active.filter { pair in runs.contains { $0.id == pair.value } }
    }
    public func clear() throws {
        try db.execute("DELETE FROM runs")
        active = [:]; runs = []; revision += 1
    }
    public func resetExclusions() throws {
        try db.execute("DELETE FROM exclusions")
        excluded.removeAll(); revision += 1
    }
    public func exclude(_ project: UUID) throws {
        let group = group(project)
        let keys = Set(group.map(\.identity))
        let affected = runs.filter { keys.contains($0.identity) }
        try db.transaction {
            for key in keys { try db.execute("INSERT OR IGNORE INTO exclusions VALUES (?)", key: key) }
            for item in affected { try db.remove(item) }
        }
        excluded.formUnion(keys)
        let ids = Set(affected.map(\.id))
        runs.removeAll { ids.contains($0.id) }
        active = active.filter { !ids.contains($0.value) }
        revision += 1
    }
    public func merge(_ from: UUID, into to: UUID) throws {
        guard from != to, !group(to).isEmpty else { return }
        var next = group(from)
        try db.transaction {
            for i in next.indices { next[i].projectID = to; try db.save(next[i]) }
        }
        for i in runs.indices where runs[i].projectID == from { runs[i].projectID = to }
    }
}
