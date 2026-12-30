import SwiftUI
import PortalCore

/// The header and its independent address buttons remain visible above the detail.
struct PagePanel: View {
    @Environment(Store.self) private var store
    let page: Page
    var gallery = false
    @State private var setup: Service?
    @State private var permission: Service?
    @State private var remote: ServiceOffer?
    @State private var waiting = false
    private var center: ServiceCenter { store.manager }
    private var source: Device? { store.pairing.paired.first { $0.id == page.sourceID } }
    private var run: ProjectRun? {
        guard !page.isRemote, let journal = store.history.journal, let id = journal.active[page.id],
              let row = journal.runs.first(where: { $0.id == id }),
              journal.livePage(row, in: [page]) != nil else { return nil }
        return row
    }

    var body: some View {
        @Bindable var navigation = store.navigation
        HStack(alignment: .top, spacing: 16) {
            if !gallery && page.group != .other {
                SitePicture(page: page)
                    .frame(width: 184, height: 115)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.09)))
                    .accessibilityLabel("網站預覽")
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Picker("網站資訊", selection: $navigation.tab) {
                        ForEach(PanelTab.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer(minLength: 0)
                    if gallery {
                        Button("收合", systemImage: "xmark.circle.fill") { navigation.collapse() }
                            .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                            .keyboardShortcut(.cancelAction)
                    }
                }
                if navigation.tab == .project { project }
                else if let source { remoteService(source) }
                else if let item = center.forPage(page) { localService(item) }
                else { Text(page.isRunning || page.isUnresponsive ? "沒有可管理的本機程序。" : "服務未啟動。").foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .padding(.horizontal, 13).padding(.bottom, 14).padding(.top, gallery ? 14 : 5)
        .sheet(item: $setup) { item in ProfileSheet(item: item, center: center) }
        .sheet(item: $permission) { item in PermissionSheet(item: item).environment(store) }
        .alert("確認遠端操作？", isPresented: Binding(get: { remote != nil }, set: { if !$0 { remote = nil } }), presenting: remote) { offer in
            Button("取消", role: .cancel) {}
            Button(offer.action.label, role: .destructive) {
                guard let source else { return }
                waiting = true
                Task {
                    let status = await store.pairing.perform(offer, peer: source)
                    waiting = false
                    store.problem = "\(offer.title) · \(status.text)"
                }
            }
        } message: { offer in
            Text("將在「\(store.origin(page))」\(offer.action.label)「\(offer.title)」。所有使用者都會受影響。")
        }
    }

    @ViewBuilder private var project: some View {
        let record = run
        let process = center.forPage(page)?.origin
        let origin = record?.origin ?? process
        VStack(alignment: .leading, spacing: 6) {
            if let folder = origin?.folder, !page.isRemote {
                Label(URL(fileURLWithPath: folder).lastPathComponent, systemImage: "folder")
                    .fontWeight(.medium).help(folder).lineLimit(1)
            } else if let project = page.project, !project.isEmpty {
                Label(project, systemImage: "folder").lineLimit(1)
            } else {
                Label(store.origin(page), systemImage: page.isRemote ? "desktopcomputer" : "laptopcomputer").lineLimit(1)
            }
            if page.isRemote {
                Label(page.project?.isEmpty == false ? store.origin(page) + " · " + access : access, systemImage: "network").foregroundStyle(.secondary).lineLimit(1)
            } else if let git = origin?.git {
                HStack(spacing: 8) {
                    if let branch = git.branch { Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1) }
                    if let repo = git.repository, GitInfo.cleanURL(repo) == repo, let url = URL(string: repo) {
                        Link("GitHub", destination: url).fixedSize().help(repo)
                    }
                }.foregroundStyle(.secondary)
            } else if let origin {
                let process = origin.process == "ssh" ? "SSH 轉送" : origin.process
                Label([process, origin.parent].compactMap { $0 }.joined(separator: " · "), systemImage: "terminal")
                    .foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text(page.group == .other ? page.subtitle : access).foregroundStyle(.secondary).lineLimit(2)
            }
            if let start = origin?.started {
                Label("已運行 " + uptime(start), systemImage: "clock").foregroundStyle(.secondary)
            }
        }
        HStack(spacing: 8) {
            if let origin, origin.folder != nil, !page.isRemote {
                Button("Finder") { open(origin, nil) }
                Button("Terminal") { open(origin, "com.apple.Terminal") }
                Button("VS Code") { open(origin, "com.microsoft.VSCode") }
            }
            if let record {
                Button {
                    store.history.requested = record.projectID
                    store.navigation.visit(.projects)
                } label: {
                    if origin?.folder != nil { Image(systemName: "clock.arrow.circlepath") }
                    else { Text("專案紀錄") }
                }.accessibilityLabel("專案紀錄").help("查看專案紀錄")
            } else if page.isRemote, let id = page.sourceID {
                Button("查詢裝置紀錄") {
                    store.navigation.source = id
                    store.navigation.visit(.projects)
                }
            }
        }.controlSize(.small)
    }

    private func open(_ origin: ProjectOrigin, _ app: String?) {
        store.history.open(origin, with: app)
    }

    private var access: String {
        guard let link = store.mainLink(page) else { return "沒有可用網址" }
        switch link.kind {
        case .local: return page.isRemote ? "配對轉送" : "本機網站"
        case .tailscale: return "Tailscale"
        case .everyone: return "公開網站"
        }
    }

    @ViewBuilder private func remoteService(_ peer: Device) -> some View {
        let offer = store.pairing.remoteOffers[peer.id]?.first {
            $0.expires > Date() && $0.title == String(page.title.prefix(160)) &&
                $0.port == page.links.first?.port
        }
        Label(peer.name, systemImage: "desktopcomputer").fontWeight(.medium).lineLimit(1)
        if let offer {
            Text("單次授權 · \(offer.expires.formatted(date: .omitted, time: .shortened)) 到期").foregroundStyle(.secondary)
            Button(waiting ? "等待確認…" : offer.action.label + "…") { remote = offer }.disabled(waiting)
        } else {
            Label("僅供查看", systemImage: "lock").foregroundStyle(.secondary)
            Text("請在來源 Mac 的「服務管理」授權此網站。").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func localService(_ item: Service) -> some View {
        HStack(spacing: 14) {
            metric("CPU", item.sample.map { String(format: "%.1f%%", $0.cpu) } ?? "—")
            metric("記憶體", item.sample.map { ByteCountFormatter.string(fromByteCount: $0.residentBytes, countStyle: .memory) } ?? "—")
            metric("運行時間", item.origin?.started.map(uptime) ?? "—")
        }.help(item.sample.map { "量測於 " + $0.time.formatted(date: .omitted, time: .standard) } ?? "暫無量測資料")
        if let restriction = item.restriction {
            Label("僅供查看 · " + restriction, systemImage: "lock").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 7) {
                Button(center.protected(item) ? "取消保護" : "保護", systemImage: center.protected(item) ? "lock.fill" : "lock.open") {
                    center.protect(item, !center.protected(item))
                }
                if !center.protected(item) {
                    if center.profile(item) != nil {
                        Button("重新啟動…") { store.navigation.review = .init(item: item, action: .restart) }
                    }
                    Button("停止…") { store.navigation.review = .init(item: item, action: .stop) }
                    Menu("更多") {
                        Button("啟動設定…") { setup = item }.disabled(item.ports.count != 1 || item.origin?.folder == nil)
                        Button("遠端授權…") { permission = item }
                        Button("所有服務") { center.focus = item.id; store.navigation.visit(.services) }
                    }.fixedSize()
                }
            }.controlSize(.small).disabled(center.busy.contains(item.id))
        }
    }
    private func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit().fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
    private func uptime(_ start: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        if seconds >= 86400 { return "\(seconds / 86400) 天 \(seconds / 3600 % 24) 時" }
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
