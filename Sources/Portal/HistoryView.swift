import SwiftUI
import PortalCore

private func dateText(_ date: Date) -> String {
    date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
}

struct HistoryView: View {
    @Environment(Store.self) private var store
    @State private var device = ""
    @State private var selected: UUID?
    @State private var query = ""
    @State private var settings = false
    @FocusState private var focused: Bool
    private var history: ProjectHistory { store.history }

    var body: some View {
        Group {
            if let journal = history.journal, !journal.failed {
                if device.isEmpty { local(journal) }
                else { RemoteHistory(device: device).id(device) }
            } else {
                ContentUnavailableView("紀錄暫時無法使用", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("請檢查本機儲存空間與權限。"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            SourceMenu(device: $device)
            Button("紀錄設定", systemImage: "slider.horizontal.3") { settings = true }.help("紀錄設定")
        }
        .onAppear { navigate(); focused = true }
        .onChange(of: history.requested) { navigate() }
        .onChange(of: store.pairing.paired.map(\.id)) {
            if !store.pairing.paired.contains(where: { $0.id == device }) { device = "" }
        }
        .onDisappear { device = ""; query = ""; selected = nil }
        .sheet(isPresented: $settings) { HistorySettings(history: history) }
        .alert("專案紀錄", isPresented: Binding(get: { history.error != nil }, set: { if !$0 { history.error = nil } })) {
            Button("好") { history.error = nil }
        } message: { Text(history.error ?? "") }
    }

    private func navigate() {
        if let id = store.navigation.source {
            device = id; store.navigation.source = nil; query = ""; return
        }
        guard let id = history.requested else { return }
        device = ""; query = ""; selected = id; history.requested = nil
    }

    private func local(_ journal: ProjectJournal) -> some View {
        let matches = journal.projects(query)
        let chosen = matches.first { $0.projectID == selected } ?? matches.first
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜尋專案、分支或埠", text: $query).textFieldStyle(.plain).focused($focused)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 10).frame(height: 30).background(.primary.opacity(0.055), in: .capsule).padding(12)
                List(selection: Binding<UUID?>(get: { chosen?.projectID }, set: { selected = $0 })) {
                    ForEach(matches) { run in
                        let live = journal.livePage(run, in: store.pages) != nil
                        HStack(spacing: 10) {
                            Circle().fill(live ? Color.green : .secondary.opacity(0.35)).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(run.title).font(.body.weight(.medium)).lineLimit(1)
                                Text([run.project, run.ports.first.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }.padding(.vertical, 5).tag(run.projectID)
                    }
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
                Text(history.recording ? "\(matches.count) 個專案" : "已暫停記錄").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(15)
            }.frame(minWidth: 190, idealWidth: 220, maxWidth: 240).background(.bar)
            Divider()
            if let chosen {
                ProjectDetail(run: chosen, journal: journal).id(chosen.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(query.isEmpty ? "尚無專案紀錄" : "找不到符合的專案", systemImage: "clock",
                    description: Text(query.isEmpty ? "啟用記錄後，可見的本機網站會出現在這裡。" : "試試網站名稱、Git 分支或連接埠。"))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct ProjectDetail: View {
    @Environment(Store.self) private var store
    let run: ProjectRun
    let journal: ProjectJournal
    @State private var merge = false
    @State private var exclude = false
    @State private var expanded = false

    var body: some View {
        let group = journal.group(run.projectID)
        let live = journal.livePage(run, in: store.pages)
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(run.title).font(.title2.bold()).lineLimit(2).textSelection(.enabled)
                        Text(live != nil ? "目前可用" : "上次看到於 \(dateText(run.lastSeen))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let live, store.mainLink(live) != nil {
                        Button("開啟網站") { Task { await store.history.openSite(run, store: store) } }.buttonStyle(.borderedProminent)
                    }
                    Menu {
                        Button("合併到其他專案…", systemImage: "arrow.triangle.merge") { merge = true }
                            .disabled(journal.projects("").count < 2)
                        Divider()
                        Button("排除此專案…", systemImage: "eye.slash", role: .destructive) { exclude = true }
                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("專案動作")
                }
                if let last = group.filter({ $0.captured != nil }).max(by: { $0.captured! < $1.captured! }),
                   let date = last.captured, let data = journal.picture(last.id), let picture = NSImage(data: data) {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(nsImage: picture).resizable().scaledToFit().frame(maxHeight: 200).clipShape(.rect(cornerRadius: 10))
                        Text("最後預覽 · \(dateText(date))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let source = run.origin, let folder = source.folder {
                    VStack(alignment: .leading, spacing: 11) {
                        Label("工作資料夾", systemImage: "folder").font(.headline)
                        Text(folder).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Button("Finder") { store.history.open(source, with: nil) }
                            Button("Terminal") { store.history.open(source, with: "com.apple.Terminal") }
                            Button("VS Code") { store.history.open(source, with: "com.microsoft.VSCode") }
                        }
                    }
                    Divider()
                }
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                    field("連接埠", run.ports.map(String.init).joined(separator: "、"))
                    if let origin = run.origin {
                        field("執行程式", origin.process)
                        if let parent = origin.parent { field("父程序", parent) }
                        if let start = origin.started { field("程序啟動", dateText(start)) }
                    } else { field("啟動來源", "無法確認") }
                    if let branch = run.origin?.git?.branch { field("Git 分支", branch) }
                    if let repo = run.origin?.git?.repository, GitInfo.cleanURL(repo) == repo, let url = URL(string: repo) {
                        GridRow {
                            Text("GitHub").foregroundStyle(.secondary)
                            Link(String(repo.dropFirst("https://github.com/".count)), destination: url)
                        }
                    }
                    field("首次看到", dateText(group.map(\.firstSeen).min() ?? run.firstSeen))
                    field("最後看到", dateText(run.lastSeen))
                    if !run.aliases.isEmpty { field("曾用名稱", run.aliases.joined(separator: "、")) }
                }
                Divider()
                DisclosureGroup("執行紀錄（\(group.count)）", isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(group) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title + " · " + item.ports.map(String.init).joined(separator: "、")).fontWeight(.medium)
                                Text("\(dateText(item.firstSeen)) 至 \(dateText(item.lastSeen))").font(.caption).foregroundStyle(.secondary)
                                if let end = item.ended { Text("未再偵測到 · \(dateText(end))").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }.padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(17)
        }
        .sheet(isPresented: $merge) { MergeView(run: run, journal: journal).environment(store) }
        .alert("排除「\(run.title)」？", isPresented: $exclude) {
            Button("取消", role: .cancel) {}
            Button("排除並清除", role: .destructive) { store.history.perform { try $0.exclude(run.projectID) } }
        } message: { Text("會刪除這組來源的紀錄和縮圖，並停止記錄。主畫面的網站不受影響。") }
    }

    private func field(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary).fixedSize()
            Text(value).textSelection(.enabled)
        }
    }
}

private struct MergeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    let run: ProjectRun
    let journal: ProjectJournal
    @State private var target: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("合併「\(run.title)」的紀錄").font(.title2.bold())
            Text("只合併歷史紀錄，網站和釘選維持原樣。合併後無法拆分。").foregroundStyle(.secondary)
            List(selection: $target) {
                ForEach(journal.projects("").filter { $0.projectID != run.projectID }) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title + " · " + item.ports.map(String.init).joined(separator: "、"))
                        Text(item.origin?.folder ?? dateText(item.lastSeen)).font(.caption).foregroundStyle(.secondary)
                    }.tag(item.projectID)
                }
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("確認合併") {
                    if let target {
                        store.history.perform { try $0.merge(run.projectID, into: target); store.history.requested = target }
                        dismiss()
                    }
                }.disabled(target == nil)
            }
        }.padding(22).frame(width: 460, height: 360)
    }
}
