import SwiftUI
import PortalCore

struct LibraryActions: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(Store.self) private var store
    let page: Page
    @Binding var showQR: Bool
    var body: some View {
        ForEach(PanelTab.allCases, id: \.self) { tab in
            Button(tab.rawValue, systemImage: tab == .project ? "folder" : "gauge.with.dots.needle.50percent") {
                if !store.library.favorite(page) { store.favoritesOnly = false }
                store.navigation.show(page, tab: tab)
                openWindow(id: "main"); NSApp.activate()
            }
        }
        Button(store.library.pinned(page) ? "取消釘選" : "釘選", systemImage: "pin") { store.library.togglePin(page) }
        Button(store.library.favorite(page) ? "移出我的最愛" : "加入我的最愛", systemImage: "star") { store.library.toggleFavorite(page) }
        if !page.scannable.isEmpty && page.isRunning {
            Button("顯示 QR Code", systemImage: "qrcode") { showQR = true }
        }
    }
}

struct CopyButton: View {
    @Environment(Store.self) private var store
    let page: Page
    @State private var copied = false
    var body: some View {
        Button {
            copied = store.copyPage(page)
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(copied ? Color.green : Color.secondary)
                .frame(width: 24, height: 24).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel("複製網址 · \(page.title)").help(copied ? "已複製" : "複製網址")
            .disabled(!page.isRunning)
            .task(id: copied) {
                if copied {
                    try? await Task.sleep(for: .seconds(1.5))
                    if !Task.isCancelled { copied = false }
                }
            }
    }
}

struct CodeCard: View {
    @Environment(Store.self) private var store
    let page: Page
    @State private var index = 0
    @State private var copied = false
    var body: some View {
        VStack(spacing: 10) {
            Text(page.title).font(.headline).lineLimit(2)
            if page.scannable.count > 1 {
                Picker("選擇網址", selection: $index) {
                    ForEach(Array(page.scannable.enumerated()), id: \.offset) { i, link in
                        Text("\(link.label) · \(String(link.port))").tag(i)
                    }
                }.labelsHidden().onChange(of: index) { copied = false }
            }
            if let link = page.scannable[safe: index], let code = LinkCode.image(link) {
                Image(decorative: code, scale: 1).interpolation(.none).resizable()
                    .frame(width: 234, height: 234).padding(5).background(.white, in: .rect(cornerRadius: 12))
                Label(link.kind == .everyone ? "公開網址，任何人都能連線" : "手機需連上有權限的 Tailscale 網路",
                      systemImage: link.kind.symbol)
                    .font(.callout).foregroundStyle(link.kind == .everyone ? Paint.open : Color.primary)
                Text(link.url).textSelection(.enabled).font(.caption.monospaced()).foregroundStyle(.secondary)
                Button(copied ? "已複製" : "複製網址", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    store.copy(link); copied = true
                }
            } else { Text("這個網址無法產生 QR Code") }
        }.multilineTextAlignment(.center).frame(width: 270).padding(18)
    }
}

struct GalleryTile: View {
    @Environment(Store.self) private var store
    let page: Page
    @State private var hovering = false
    @State private var showQR = false
    @ViewBuilder private var actions: some View {
        LibraryActions(page: page, showQR: $showQR)
        Divider()
        ForEach(page.links) { link in
            Button("開啟 \(link.label) · \(String(link.port))") { store.open(link, of: page) }.disabled(!page.isRunning)
        }
        Button("複製網址", systemImage: "doc.on.doc") { store.copyPage(page) }
    }
    var body: some View {
        let selected = store.navigation.expanded == page.libraryKey
        VStack(alignment: .leading, spacing: 0) {
            Button { store.navigation.toggle(page) } label: {
                SitePicture(page: page).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("\(selected ? "收合" : "展開")預覽 · \(page.title)")
            Divider()
            HStack(spacing: 6) {
                Button { store.navigation.toggle(page) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            if store.library.pinned(page) { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.tint) }
                            if store.library.favorite(page) { Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange) }
                            Text(page.title).font(.headline).lineLimit(1)
                        }
                        Text(page.isRunning ? store.origin(page) : page.offlineText + " · " + store.origin(page)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain)
                ForEach(page.links.prefix(2)) { link in
                    Plate(link: link, isCompact: true, isLit: page.isRunning && (link.kind != .tailscale || store.tailscale == .connected),
                          viaPeer: page.isRemote && link.kind == .local) {
                        store.open(link, of: page)
                    }.accessibilityLabel("開啟 \(page.title) · \(String(link.port))").help(page.isRemote && link.kind == .local ? "透過配對裝置開啟" : link.help)
                }
            }.padding(.horizontal, 11).frame(height: 54)
                .foregroundStyle(page.isRunning ? Color.primary : Color.secondary)
                .saturation(page.isRunning ? 1 : 0)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                CopyButton(page: page)
                Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("\(page.title)的更多動作")
            }.padding(4).background(.regularMaterial, in: .capsule).padding(8)
                .opacity(hovering ? 1 : 0)
                .popover(isPresented: $showQR) { CodeCard(page: page).environment(store) }
        }
        .background(.background, in: .rect(cornerRadius: 14))
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(hovering || selected ? Color.accentColor : .primary.opacity(0.14), lineWidth: hovering || selected ? 1.6 : 0.7))
        .shadow(color: .black.opacity(0.045), radius: 4, y: 2)
        .onHover { hovering = $0 }
        .contextMenu { actions }
    }
}

struct Gallery: View {
    @Environment(Store.self) private var store
    @State private var columns = 2
    var body: some View {
        let pages = store.visible
        let pins = pages.filter(store.library.pinned)
        let local = pages.filter { !$0.isRemote && !store.library.pinned($0) }
        VStack(alignment: .leading, spacing: 12) {
            if !pins.isEmpty {
                Label("已釘選", systemImage: "pin.fill").font(.headline).padding(.leading, 12)
                tiles(pins, section: "pins")
            }
            LocalHeading(empty: local.isEmpty)
            if !local.isEmpty { tiles(local, section: "local") }
            ForEach(store.pairing.paired) { device in
                let remote = pages.filter { $0.sourceID == device.id && !store.library.pinned($0) }
                if !remote.isEmpty || (!store.favoritesOnly && store.pairing.remote[device.id]?.isEmpty != false) {
                    PeerHeader(device: device)
                    if !remote.isEmpty { tiles(remote, section: device.id) }
                }
            }
        }.frame(maxWidth: .infinity)
        .onGeometryChange(for: Int.self) { max(1, Int(($0.size.width + 14) / 244)) } action: { columns = $0 }
    }

    private func tiles(_ sorted: [Page], section: String) -> some View {
        LazyVStack(spacing: 14) {
            ForEach(Array(stride(from: 0, to: sorted.count, by: columns)), id: \.self) { start in
                let row = Array(sorted[start..<min(start + columns, sorted.count)])
                let selected = row.first { $0.libraryKey == store.navigation.expanded }
                VStack(spacing: 9) {
                    HStack(spacing: 14) {
                        ForEach(row) { page in GalleryTile(page: page) }
                        ForEach(row.count..<columns, id: \.self) { _ in Color.clear.frame(height: 1) }
                    }
                    if let selected {
                        PagePanel(page: selected, gallery: true)
                            .background(Paint.card, in: .rect(cornerRadius: 12))
                    }
                }.id(selected?.libraryKey ?? "gallery-\(section)-\(start)")
            }
        }
    }
}
