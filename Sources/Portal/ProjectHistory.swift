import AppKit
import PortalCore
import Observation

@MainActor @Observable final class ProjectHistory {
    private(set) var journal: ProjectJournal?
    var requested: UUID?
    var error: String?
    var days: Int = 30 {
        didSet {
            defaults.set(days, forKey: "historyDays")
            perform { try $0.expire(days: days) }
        }
    }
    var keepPictures = false {
        didSet {
            defaults.set(keepPictures, forKey: "historyPictures")
            if !keepPictures { perform { try $0.clearPictures() } }
        }
    }
    var recording = true {
        didSet {
            defaults.set(!recording, forKey: "pauseHistory")
            updateSharing()
        }
    }
    @ObservationIgnored private var defaults = UserDefaults.standard
    @ObservationIgnored private weak var pairing: Pairing?
    @ObservationIgnored private var origins: [Int: ProjectOrigin] = [:]
    @ObservationIgnored private var gitCache: [String: (Date, GitInfo?)] = [:]
    @ObservationIgnored private var inspecting = Set<String>()

    func start(_ store: Store, defaults: UserDefaults) {
        self.defaults = defaults
        pairing = store.pairing
        do {
            let temp = ProcessInfo.processInfo.environment["PORTAL_STORE"] != nil
            let path = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Portal")
                .appending(path: "History/projects.sqlite")
            journal = try ProjectJournal(file: temp ? nil : path)
            if defaults.data(forKey: "library-backup-1.3") == nil, let old = defaults.data(forKey: "library-v1") {
                defaults.set(old, forKey: "library-backup-1.3")
            }
            let saved = defaults.integer(forKey: "historyDays")
            days = [7, 30, 90].contains(saved) ? saved : 30
            keepPictures = defaults.bool(forKey: "historyPictures")
            recording = !defaults.bool(forKey: "pauseHistory")
            // Remove any entries hidden while an earlier version was in use before answering peers.
            if !store.hiddenKeys.isEmpty { journal?.purgeHidden(store.hiddenKeys) }
            updateSharing()
        } catch { self.error = "無法開啟本機紀錄，原本的網站清單仍可使用。" }
    }

    private func updateSharing() {
        guard recording, let journal, !journal.failed else { pairing?.history = nil; return }
        pairing?.history = { [weak journal] in journal?.hits($0, shareLocal: $1) ?? [] }
    }

    func perform(_ action: (ProjectJournal) throws -> Void) {
        guard let journal else { return }
        do { try action(journal) }
        catch { self.error = "無法更新本機紀錄，請檢查剩餘空間和檔案權限。" }
    }

    func update(_ store: Store, sources: [Int: ProjectOrigin]? = nil) {
        guard let journal else { return }
        if let sources { origins = sources }
        let now = Date()
        gitCache = gitCache.filter { now.timeIntervalSince($0.value.0) < 300 }
        var current = origins
        for page in store.pages where recording && page.group != .other {
            guard let port = page.localPort, let path = current[port]?.folder, let id = current[port]?.folderID else { continue }
            current[port]?.git = gitCache[id]?.1
            if now.timeIntervalSince(gitCache[id]?.0 ?? .distantPast) >= 60, inspecting.insert(id).inserted {
                Task { [weak store] in
                    let git = await Task.detached(priority: .utility) { GitInfo.inspect(path) }.value
                    gitCache[id] = (.now, git)
                    inspecting.remove(id)
                    if let store { update(store) }
                }
            }
        }
        let pages = store.pages.filter { recording || $0.note == .hidden }
        journal.observe(pages, origins: recording ? current : [:], days: days, hiddenKeys: store.hiddenKeys)
        if journal.failed { updateSharing(); error = "紀錄寫入失敗，已暫停分享紀錄。" }
    }

    func savePicture(_ picture: NSImage, page: Page) {
        guard recording, keepPictures, !page.isRemote, let journal, journal.active[page.id] != nil,
              let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let bytes = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.78]) else { return }
        journal.remember(bytes, for: page)
    }

    func openSite(_ run: ProjectRun, store: Store) async {
        guard let journal, let page = journal.livePage(run, in: store.pages) else { return }
        if let port = page.localPort {
            let listener = await Store.currentListener(port)
            guard let listener, let expected = run.origin, let now = ProjectOrigin.capture(listener),
                  expected.pid == now.pid, expected.started == now.started, expected.folderID == now.folderID else {
                error = "網站的程序已變更或無法確認。請從主畫面重新整理後開啟。"
                store.refresh()
                return
            }
        }
        guard let current = journal.livePage(run, in: store.pages), current == page,
              let link = store.mainLink(page) else { return }
        store.open(link, of: page)
    }

    func open(_ origin: ProjectOrigin, with id: String?) {
        guard let directory = origin.validFolder else { error = "原資料夾已搬移或無法讀取。"; return }
        if let id {
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                error = "這台 Mac 沒有安裝這個應用程式。"; return
            }
            NSWorkspace.shared.open([directory], withApplicationAt: app, configuration: .init()) { [weak self] _, failure in
                if failure != nil { Task { @MainActor in self?.error = "無法用指定的應用程式開啟資料夾。" } }
            }
        } else if !NSWorkspace.shared.open(directory) { error = "無法在 Finder 開啟資料夾。" }
    }
}
