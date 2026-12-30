import PortalCore
import SwiftUI

struct PeerHeader: View {
    @Environment(Store.self) private var store
    let device: Device
    var compact = false
    var body: some View {
        let list = store.pairing.remote[device.id]
        HStack(spacing: 7) {
            Image(systemName: "desktopcomputer")
            Text(device.name).font(compact ? .caption.bold() : .headline).lineLimit(1)
            Spacer(minLength: 4)
            Circle().fill(list == nil ? Color.secondary : .green).frame(width: 7, height: 7)
            Text(list.map { $0.isEmpty ? "沒有分享的頁面" : "已連線" } ?? "尚未連線")
                .font(compact ? .caption : .callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, compact ? 8 : 12).frame(height: compact ? 30 : 26)
        .help(device.ip)
    }
}

struct DevicesView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Device?
    @State private var includeLocal = false
    @State private var removing: Device?
    private var pairing: Pairing { store.pairing }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("裝置配對").font(.title2.bold())
                Spacer()
                Button("重新整理", systemImage: "arrow.clockwise") { store.refresh() }.labelStyle(.iconOnly)
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if let me = pairing.me {
                Label("這台 Mac　\(me.name) · \(me.ip)", systemImage: "laptopcomputer")
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("在兩台 Mac 打開「入口」，於兩分鐘內各自選取對方並確認配對。請核對兩邊的 Tailscale IP。")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error = pairing.error { Text(error).foregroundStyle(.orange) }
                    if !pairing.paired.isEmpty {
                        Text("已配對").font(.headline)
                        ForEach(pairing.paired) { device in row(device, paired: true) }
                    }
                    Text("Tailscale 上的其他 Mac").font(.headline)
                    let available = pairing.devices.filter { !pairing.approved($0.id) }
                    if available.isEmpty {
                        Text(pairing.me == nil ? "請先連上 Tailscale。" : "目前沒有其他可配對的 Mac。").foregroundStyle(.secondary)
                    }
                    ForEach(available) { device in row(device, paired: false) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("只和信任的 Mac 配對。對方可使用網頁本身提供的功能。隱藏的頁面、SSH 轉送和「其他」不會分享。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24).frame(width: 540, height: 480)
        .sheet(item: $selected) { peer in
            VStack(alignment: .leading, spacing: 14) {
                Text("與 \(peer.name) 配對？").font(.title2.bold())
                Text(peer.ip).monospacedDigit().textSelection(.enabled)
                Text("配對後，雙方可看到彼此的 Tailscale 網頁。能否開啟仍取決於 Tailscale 的存取權限。")
                Toggle("也讓對方開啟這台 Mac 的 localhost 網頁", isOn: $includeLocal)
                Text("包含目前和之後新增的可見網頁。部分網站沒有登入保護，對方可以直接操作。")
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("取消") { selected = nil }.keyboardShortcut(.cancelAction)
                    Button("確認配對") { pairing.startPairing(peer, shareLocal: includeLocal); selected = nil }
                        .buttonStyle(.borderedProminent)
                }
            }.padding(24).frame(width: 420).fixedSize(horizontal: false, vertical: true)
        }
        .alert("取消配對？", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { device in
            Button("取消配對", role: .destructive) { pairing.forget(device.id) }
            Button("保留", role: .cancel) {}
        } message: { Text("將停止和「\($0.name)」交換服務並中斷轉送。已知的 Tailscale 網址仍沿用原本權限。") }
    }

    private func row(_ device: Device, paired: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name).fontWeight(.medium).lineLimit(1)
                    Text("\(device.ip) · \(status(device, paired))").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if paired {
                    Button("取消配對") { removing = device }
                } else if pairing.pending(device.id) {
                    Button("停止等待") { pairing.cancel(device.id) }
                } else {
                    Button("配對") { includeLocal = false; selected = device }
                        .disabled(!pairing.listening || !device.online)
                }
            }
            if paired {
                Toggle("分享這台 Mac 的 localhost 網頁", isOn: Binding { pairing.sharesLocal(device.id) }
                    set: { pairing.setSharing(device.id, enabled: $0) }).controlSize(.small)
            }
            if paired {
                Toggle("允許對方搜尋這台 Mac 的網站紀錄", isOn: Binding { pairing.sharesHistory(device.id) }
                    set: { pairing.setHistory(device.id, enabled: $0) }).controlSize(.small)
                Text("只回傳名稱、連接埠和最後看到時間。localhost 須同時開啟上方分享。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let text = pairing.notices[device.id] { Text(text).foregroundStyle(.orange) }
        }
        .padding(12).background(Paint.card, in: .rect(cornerRadius: 12))
    }
    private func status(_ device: Device, _ paired: Bool) -> String {
        if paired { return pairing.remote[device.id] == nil ? "尚未連線" : "已連線" }
        if pairing.pending(device.id) { return "等待對方確認配對…" }
        return device.online ? "Tailscale 在線" : "離線"
    }
}
