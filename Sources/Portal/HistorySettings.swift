import PortalCore
import SwiftUI

struct HistorySettings: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var history: ProjectHistory
    @State private var clear = false
    @State private var pictures = false
    @State private var reset = false
    @State private var shorter: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("紀錄設定").font(.title2.bold())
            Toggle("記錄這台 Mac 的網站", isOn: $history.recording)
            Text("只記錄可見的本機網站。暫停後保留既有紀錄，並暫停對外查詢。")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            Picker("保留時間", selection: Binding(get: { history.days }, set: { days in
                if days < history.days { shorter = days } else { history.days = days }
            })) {
                ForEach([7, 30, 90], id: \.self) { Text("\($0) 天").tag($0) }
            }.pickerStyle(.segmented)
            Divider()
            Toggle("在這台 Mac 保存最後一次預覽", isOn: Binding(get: { history.keepPictures }, set: { enabled in
                if enabled { history.keepPictures = true } else { pictures = true }
            }))
            Text("只保存你查看過的本機網站縮圖，可能含私人內容。關閉時會清除已保存的圖片。")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let journal = history.journal, journal.exclusionCount > 0 {
                Button("恢復記錄已排除的來源（\(journal.exclusionCount)）") { reset = true }
            }
            Divider()
            HStack {
                Button("清除紀錄…", role: .destructive) { clear = true }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(23).frame(width: 440)
        .alert("清除本機紀錄與縮圖？", isPresented: $clear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { history.perform { try $0.clear() } }
        } message: { Text("保留釘選、最愛和排除設定。啟用記錄時，正在執行的網站會重新出現。") }
        .alert("清除保存的縮圖並停用？", isPresented: $pictures) {
            Button("取消", role: .cancel) {}
            Button("清除並停用", role: .destructive) { history.keepPictures = false }
        }
        .alert("恢復所有已排除的來源？", isPresented: $reset) {
            Button("取消", role: .cancel) {}
            Button("恢復記錄") { history.perform { try $0.resetExclusions() } }
        }
        .alert("刪除超過保留期限的紀錄與縮圖？", isPresented: Binding(get: { shorter != nil }, set: { if !$0 { shorter = nil } })) {
            Button("取消", role: .cancel) {}
            Button("改為 \(shorter ?? 0) 天", role: .destructive) { if let shorter { history.days = shorter } }
        }
    }
}

struct RemoteHistory: View {
    @Environment(Store.self) private var store
    let device: String
    @State private var query = ""
    @State private var hits: [HistoryHit]?
    @State private var busy = false
    @State private var failed = false
    @State private var request: UUID?
    private var allowed: Bool? { store.pairing.searchPermission[device] }
    private func reset() { request = nil; busy = false; hits = nil; failed = false }
    var body: some View {
        VStack(spacing: 16) {
            if allowed == true {
                HStack {
                    TextField("網站名稱或連接埠", text: $query).textFieldStyle(.roundedBorder)
                        .onSubmit { search() }.onChange(of: query) { reset() }
                    Button("搜尋") { search() }.disabled(busy || query.isEmpty)
                }
                if busy { Spacer(); ProgressView() }
                else if failed { Text("查詢失敗，請確認連線、授權及關鍵字長度。").foregroundStyle(.secondary) }
                else if let hits {
                    if hits.isEmpty { ContentUnavailableView("沒有符合的紀錄", systemImage: "magnifyingglass") }
                    else {
                        List(hits) { hit in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(hit.title).font(.headline)
                                    Text("最後看到 · \(dateTextForHit(hit.lastSeen))").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(hit.ports.map(String.init).joined(separator: "、")).monospacedDigit()
                            }.padding(.vertical, 6)
                        }.listStyle(.inset)
                    }
                } else {
                    ContentUnavailableView("搜尋這台 Mac 的紀錄", systemImage: "clock.arrow.circlepath",
                        description: Text("按 Return 才會送出關鍵字。結果只在此視窗暫時顯示。"))
                }
            } else {
                let connected = store.pairing.remote[device] != nil
                ContentUnavailableView(connected ? "尚未開放紀錄查詢" : "裝置尚未連線", systemImage: connected ? "lock" : "desktopcomputer",
                    description: Text(connected ? "請在來源 Mac 的「裝置配對」允許搜尋紀錄，並確認雙方都使用 1.3 以上版本。" : "連線恢復後即可檢查對方的分享設定。"))
            }
            Spacer(minLength: 0)
        }.padding(22)
        .onDisappear { reset(); query = "" }
        .onChange(of: allowed) { reset() }
        .task(id: request) {
            guard let id = request else { return }
            let results = await store.pairing.searchHistory(query, on: device)
            guard !Task.isCancelled, id == request, allowed == true else { return }
            busy = false; hits = results; failed = results == nil
            try? await Task.sleep(for: .seconds(60))
            if id == request { reset() }
        }
    }
    private func search() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !busy else { return }
        reset(); busy = true; request = UUID()
    }
    private func dateTextForHit(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
}
