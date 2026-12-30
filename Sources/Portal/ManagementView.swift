import SwiftUI
import PortalCore

private struct Review: Identifiable {
    let id = UUID()
    let items: [Service]
    let action: ServiceAction
}

private struct RemoteReview: Identifiable {
    let peer: Device
    let offer: ServiceOffer
    var id: UUID { offer.id }
}

struct ManagementView: View {
    @Environment(Store.self) private var store
    private var center: ServiceCenter { store.manager }
    @State private var selected: UUID?
    @State private var device = ""
    @State private var editing = false
    @State private var checked: Set<UUID> = []
    @State private var review: Review?
    @State private var configure: Service?
    @State private var authorizing: Service?
    @State private var remote: RemoteReview?
    @State private var waiting = false
    @State private var log = false
    @State private var rules = false
    @State private var notice: String?
    private var chosen: Service? { selected.flatMap(center.service) ?? center.services.first }

    var body: some View {
        VStack(spacing: 0) {
            if device.isEmpty { local }
            else if let peer = store.pairing.paired.first(where: { $0.id == device }) { remoteView(peer) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            SourceMenu(device: $device)
            Button("操作紀錄", systemImage: "clock.arrow.circlepath") { log = true }.help("操作紀錄")
            Menu("管理設定", systemImage: "slider.horizontal.3") {
                Picker("未從入口開啟時提醒", selection: Binding(get: { center.reminderMinutes }, set: { center.reminderMinutes = $0 })) {
                    Text("關閉").tag(0)
                    Text("30 分鐘").tag(30)
                    Text("2 小時").tag(120)
                    Text("8 小時").tag(480)
                }
                Divider()
                Button("保護清單與啟動設定") { rules = true }
                Button("遠端授權清單") { authorizing = chosen }.disabled(chosen == nil)
            }
        }
        .onAppear { navigate() }
        .onChange(of: center.focus) { navigate() }
        .onChange(of: device) { _ , _ in editing = false; checked = []; notice = nil }
        .onChange(of: store.pairing.paired.map(\.id)) {
            if !store.pairing.approved(device) { device = "" }
        }
        .onChange(of: center.services.map(\.id)) { _, ids in checked.formIntersection(ids) }
        .onDisappear { editing = false; checked = []; notice = nil }
        .sheet(item: $review) { request in
            ReviewSheet(items: request.items, action: request.action, center: center)
        }
        .sheet(item: $configure) { service in ProfileSheet(item: service, center: center) }
        .sheet(item: $authorizing) { item in PermissionSheet(item: item).environment(store) }
        .sheet(isPresented: $rules) { RulesSheet(center: center) }
        .sheet(isPresented: $log) { EventSheet(center: center) }
        .alert("服務管理", isPresented: Binding(get: { notice != nil || center.issue != nil }, set: { if !$0 { notice = nil; center.issue = nil } })) {
            Button("好") { notice = nil; center.issue = nil }
        } message: { Text(notice ?? center.issue ?? "") }
        .alert("確認遠端操作？", isPresented: Binding(get: { remote != nil }, set: { if !$0 { remote = nil } }), presenting: remote) { target in
            Button("取消", role: .cancel) {}
            Button(target.offer.action.label, role: .destructive) {
                waiting = true
                Task {
                    let result = await store.pairing.perform(target.offer, peer: target.peer)
                    waiting = false; notice = target.offer.title + " · " + result.text
                }
            }
        } message: { target in
            Text("將在「\(target.peer.name)」\(target.offer.action.label)「\(target.offer.title)」（\(String(target.offer.port))）。所有正在使用它的人都會受影響。")
        }
    }

    private func navigate() {
        if let focus = center.focus {
            device = ""; selected = focus; editing = false; checked = []; center.focus = nil
        }
    }

    @ViewBuilder private var local: some View {
        if center.services.isEmpty {
            ContentUnavailableView("沒有正在執行的網站", systemImage: "desktopcomputer",
                                   description: Text("找到本機網站後，會在這裡顯示程序資訊。"))
        } else {
            HStack(spacing: 8) {
                Text("網站").frame(maxWidth: .infinity, alignment: .leading)
                Text("CPU").frame(width: 65, alignment: .trailing)
                Text("記憶體").frame(width: 90, alignment: .trailing)
                Text("運行時間").frame(width: 98, alignment: .trailing)
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 26).padding(.vertical, 12)
            Divider().padding(.horizontal, 18)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(center.services) { service in row(service) }
                }.padding(.horizontal, 12).padding(.vertical, 7)
            }
            Divider()
            if let item = chosen {
                VStack(alignment: .leading, spacing: 11) {
                    if editing {
                        let list = center.services.filter { checked.contains($0.id) && center.allowed($0) }
                        HStack {
                            Button("全選可停止的服務") { checked = Set(center.services.filter(center.allowed).map(\.id)) }
                            Spacer()
                            Button("取消") { editing = false; checked = [] }
                            Button("檢查並停止（\(list.count)）") {
                                review = Review(items: list, action: .stop); editing = false; checked = []
                            }.disabled(list.isEmpty)
                        }
                    } else {
                        HStack(spacing: 10) {
                            Text(item.title).font(.headline).lineLimit(1)
                            if let origin = item.origin { Text("\(origin.process) · PID \(String(origin.pid))").foregroundStyle(.secondary) }
                            Spacer()
                            if let sample = item.sample { Text("量測於 \(sample.time.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary) }
                        }
                        Text(explanation(item)).font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("批次選取") { editing = true }.disabled(!center.services.contains(where: center.allowed))
                            Spacer()
                            Button(center.protected(item) ? "取消保護" : "保護", systemImage: center.protected(item) ? "lock.fill" : "lock.open") {
                                center.protect(item, !center.protected(item))
                            }.disabled(item.restriction != nil || center.busy.contains(item.id))
                            Menu("更多") {
                                Button("啟動設定…") { configure = item }.disabled(!center.allowed(item) || item.ports.count != 1 || item.origin?.folder == nil)
                                Button("遠端授權…") { authorizing = item }
                            }.fixedSize()
                            Button("重新啟動…") { review = Review(items: [item], action: .restart) }
                                .disabled(!center.allowed(item) || center.profile(item) == nil || center.busy.contains(item.id))
                                .help("先在「更多」確認這台 Mac 的啟動設定")
                            Button("停止…") { review = Review(items: [item], action: .stop) }
                                .disabled(!center.allowed(item) || center.busy.contains(item.id))
                        }
                    }
                }.padding(14).background(.bar)
            }
        }
    }

    private func explanation(_ item: Service) -> String {
        if let reason = item.restriction { return "僅供查看 · \(reason)。數值屬於監聽程序，可能包含其他服務。" }
        if center.protected(item) { return "已保護。這個程序及其所有連接埠都不會被停止或重新啟動。" }
        let status = center.lastOpen(item).map { "上次從入口開啟 · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "從入口開啟的時間未知"
        return status + "　·　" + (item.ports.count > 1 ? "同一程序提供多個網站，停止會一併中斷。" : "僅統計監聽程序，不含子程序。")
    }

    private func row(_ item: Service) -> some View {
        let highlighted = editing ? checked.contains(item.id) : chosen?.id == item.id
        return Button {
            if editing {
                if !checked.insert(item.id).inserted { checked.remove(item.id) }
            } else { selected = item.id }
        } label: {
            HStack(spacing: 8) {
                if editing {
                    Image(systemName: highlighted ? "checkmark.square.fill" : "square").foregroundStyle(.tint)
                }
                if let page = item.pages.first {
                    PageIcon(page: page, image: page.localPort.flatMap { store.icons[$0] }, size: 27)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(item.title).font(.body.weight(.medium)).lineLimit(1)
                        if center.protected(item) { Image(systemName: "lock.fill").font(.caption) }
                        if center.busy.contains(item.id) { ProgressView().controlSize(.small) }
                    }
                    Text(item.ports.isEmpty ? "無本機程序" : item.portText + (item.pages.contains(where: \.isUnresponsive) ? " · 無回應" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(item.sample.map { String(format: "%.1f%%", $0.cpu) } ?? "—").frame(width: 65, alignment: .trailing)
                Text(item.sample.map { ByteCountFormatter.string(fromByteCount: $0.residentBytes, countStyle: .memory) } ?? "—")
                    .frame(width: 90, alignment: .trailing)
                Text(item.origin?.started.map { elapsed($0) } ?? "—").frame(width: 98, alignment: .trailing)
            }.foregroundStyle(item.pages.allSatisfy(\.isUnresponsive) ? Color.secondary : Color.primary)
                .monospacedDigit().padding(.horizontal, 14).frame(height: 51).contentShape(.rect)
                .background(Color.accentColor.opacity(highlighted ? 0.12 : 0), in: .rect(cornerRadius: 10))
        }.buttonStyle(.plain).disabled(editing && !center.allowed(item)).help(item.title)
    }

    private func elapsed(_ start: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        if seconds >= 86400 { return "\(seconds / 86400) 天 \(seconds / 3600 % 24) 時" }
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    @ViewBuilder private func remoteView(_ peer: Device) -> some View {
        let offers = (store.pairing.remoteOffers[peer.id] ?? []).filter { $0.expires > Date() }
        if offers.isEmpty {
            ContentUnavailableView(store.pairing.remote[peer.id] == nil ? "尚未連線" : "沒有可用的單次授權",
                                   systemImage: "lock", description: Text("請在來源 Mac 的「服務管理」選取網站，從「更多」開啟遠端授權。雙方需使用 1.3 以上版本。"))
        } else {
            List(offers) { offer in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(offer.title).font(.headline)
                        Text("\(String(offer.port)) · \(offer.expires.formatted(date: .omitted, time: .shortened)) 到期").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(offer.action.label + "…") { remote = RemoteReview(peer: peer, offer: offer) }.disabled(waiting)
                }.padding(.vertical, 8)
            }
            if waiting { ProgressView("正在等待來源 Mac 確認…").padding() }
        }
    }
}
