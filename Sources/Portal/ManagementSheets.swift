import SwiftUI
import PortalCore

struct ReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let items: [Service]
    let action: ServiceAction
    let center: ServiceCenter
    @State private var working = false
    @State private var results: [UUID:ServiceResult] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(results.isEmpty ? "確認\(action.label) \(items.count) 個程序？" : "操作結果").font(.title2.bold())
            Text("下列網站會一起中斷。每個程序執行前都會重新檢查身分、連接埠與保護設定。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Text("PID \(String(item.pid ?? 0)) · \(item.portText)").foregroundStyle(.secondary)
                            if let result = results[item.id] { Text(result.text).fontWeight(.medium) }
                            else if !center.allowed(item) { Text("不可用，會略過").foregroundStyle(.orange) }
                            if action == .restart, let profile = center.profile(item) {
                                Text(([profile.path] + profile.arguments).joined(separator: " ")).font(.callout.monospaced()).textSelection(.enabled)
                                Text(profile.folder).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(12)
            }.frame(height: min(280, CGFloat(items.count * 90 + (action == .restart ? 90 : 0))))
                .background(.primary.opacity(0.04), in: .rect(cornerRadius: 10))
            HStack {
                if working { ProgressView().controlSize(.small); Text("處理中…") }
                Spacer()
                if results.isEmpty {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                    Button("確認" + action.label, role: .destructive) {
                        working = true
                        Task {
                            if action == .stop { results = await center.batch(items) }
                            else if let item = items.first { results[item.id] = await center.execute(item, action: action) }
                            working = false
                        }
                    }.disabled(working || !items.contains(where: center.allowed))
                } else { Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
            }
        }.padding(23).frame(width: 470).interactiveDismissDisabled(working)
    }
}

struct ProfileSheet: View {
    let item: Service
    let center: ServiceCenter
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var issue = false
    @State private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("啟動設定").font(.title2.bold())
            Text(item.title + " · " + item.portText).font(.headline)
            Text(item.executable ?? "").font(.callout.monospaced()).textSelection(.enabled)
            Label(item.origin?.folder ?? "", systemImage: "folder").foregroundStyle(.secondary).textSelection(.enabled)
            Text("程式參數，每行一個").font(.headline)
            TextEditor(text: $input).font(.body.monospaced()).frame(height: 100).padding(6)
                .background(.background, in: .rect(cornerRadius: 9))
                .onChange(of: input) { confirmed = false; issue = false }
            Text("只填參數，不要加程式名稱、引號或密碼。設定以明文存在本機。重新啟動會先停止原程序，使用基本環境執行，無法沿用終端機的環境變數。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("我已核對程式、資料夾及參數，確認可在原連接埠啟動", isOn: $confirmed)
            if issue { Text("無法儲存，請確認服務仍在執行及參數正確。").foregroundStyle(.orange) }
            HStack {
                if center.profile(item) != nil {
                    Button("刪除設定", role: .destructive) {
                        if center.configure(item, arguments: nil) { dismiss() } else { issue = true }
                    }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("儲存") {
                    if center.configure(item, arguments: input.split(whereSeparator: \.isNewline).map(String.init)) { dismiss() }
                    else { issue = true }
                }.disabled(!confirmed || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 480)
            .onAppear { input = center.profile(item)?.arguments.joined(separator: "\n") ?? "" }
    }
}

struct PermissionSheet: View {
    let item: Service
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var peer = ""
    @State private var action = ServiceAction.stop
    private var center: ServiceCenter { store.manager }
    var body: some View {
        let devices = store.pairing.paired.filter {
            store.pairing.remoteOffers[$0.id] != nil && (item.pages.first?.group != .local || store.pairing.sharesLocal($0.id))
        }
        VStack(alignment: .leading, spacing: 13) {
            Text("單次遠端授權").font(.title2.bold())
            Text(item.title + " · " + item.portText).font(.headline)
            if devices.isEmpty || item.pages.count != 1 || !center.allowed(item) {
                Text("僅適用於未受保護的單一網站。對方需已連線並使用 1.3 以上版本，localhost 另需開啟分享。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("允許裝置", selection: $peer) {
                    Text("選擇一台 Mac").tag("")
                    ForEach(devices) { Text($0.name + " · " + $0.ip).tag($0.id) }
                }
                Picker("允許動作", selection: $action) {
                    Text("停止").tag(ServiceAction.stop)
                    if center.profile(item) != nil { Text("重新啟動").tag(ServiceAction.restart) }
                }.pickerStyle(.segmented)
                Text("這台 Mac 將直接執行對方確認的操作。30 分鐘內限一次，斷線或程序更換會失效。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("允許\(action.label)一次") {
                    if let device = devices.first(where: { $0.id == peer }) {
                        store.pairing.allow(item, peer: device, action: action); peer = ""
                    }
                }.disabled(peer.isEmpty)
            }
            Divider()
            Text("所有有效授權").font(.headline)
            if center.grants.isEmpty { Text("尚無授權").foregroundStyle(.secondary) }
            else {
                ScrollView {
                    ForEach(center.grants) { grant in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(grant.offer.title).lineLimit(1)
                                Text((store.pairing.paired.first { $0.id == grant.peer }?.name ?? grant.peer) + " · " + grant.offer.action.label + " · " + grant.offer.expires.formatted(date: .omitted, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("撤銷") { center.revoke(grant.id) }
                        }
                    }
                }.frame(height: 95)
            }
            HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 460)
    }
}

struct EventSheet: View {
    let center: ServiceCenter
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("操作紀錄").font(.title2.bold())
            Text("本機保留最近 100 筆，包含授權與遠端操作。").foregroundStyle(.secondary)
            List(center.events) { event in
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.item).fontWeight(.medium)
                    Text(event.detail).font(.callout)
                    Text(event.date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary).font(.caption)
                }.padding(.vertical, 4)
            }.overlay { if center.events.isEmpty { ContentUnavailableView("尚無操作", systemImage: "clock") } }
            HStack {
                Button("清除紀錄…") { confirm = true }.disabled(center.events.isEmpty)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 500, height: 420)
            .alert("清除這台 Mac 的操作紀錄？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) { center.clearEvents() }
            }
    }
}

struct RulesSheet: View {
    let center: ServiceCenter
    @Environment(\.dismiss) private var dismiss
    @State private var remove: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("保護清單與啟動設定").font(.title2.bold())
            Text("關閉網站後仍會保留這些設定。取消保護不會停止網站。").foregroundStyle(.secondary)
            List {
                Section("受保護的服務") {
                    if center.protections.isEmpty { Text("尚未設定保護").foregroundStyle(.secondary) }
                    ForEach(center.protections) { item in
                        HStack {
                            Text(item.title).lineLimit(1)
                            Text(item.ports).foregroundStyle(.secondary)
                            Spacer()
                            Button("取消保護") { center.removeProtection(item.id) }
                        }
                    }
                }
                Section("本機啟動設定") {
                    if center.profiles.isEmpty { Text("尚無啟動設定").foregroundStyle(.secondary) }
                    ForEach(center.profiles.keys.sorted(), id: \.self) { key in
                        if let profile = center.profiles[key] {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(URL(fileURLWithPath: profile.path).lastPathComponent + " · " + String(key.split(separator: "|").last ?? ""))
                                    Text(profile.folder).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer()
                                Button("刪除…") { remove = key }
                            }
                        }
                    }
                }
            }
            HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 490, height: 400)
            .alert("刪除這組啟動設定？", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } })) {
                Button("取消", role: .cancel) {}
                Button("刪除", role: .destructive) { if let key = remove { center.removeProfile(key) } }
            }
    }
}
