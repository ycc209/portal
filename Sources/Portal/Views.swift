import PortalCore
import SwiftUI

private func solid(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

extension Color {
    /// One color for a light window and one for a dark one, each as 0xRRGGBB.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? solid(dark) : solid(light) })
    }
}

/// The app's own colors. The blue and the warm light are the ones on its icon.
enum Paint {
    /// Tailscale: a door that your other devices can also come in by.
    static let shared = Color(light: 0x1767D9, dark: 0x2374E8)
    /// Public: a door that stands open to anyone.
    static let open = Color(light: 0xC2410C, dark: 0xD9480F)
    /// The light in the doorway, for a page that is new.
    static let light = Color(light: 0xFFD65C, dark: 0xFFD65C)
    static let lightInk = Color(light: 0x4A3200, dark: 0x4A3200)
    /// Under a group of rows.
    static let card = Color.primary.opacity(0.04)
}

extension PageLink.Kind {
    var symbol: String {
        switch self {
        case .tailscale: "macbook.and.iphone"
        case .everyone: "globe"
        case .local: "laptopcomputer"
        }
    }
    var paint: Color? {
        switch self {
        case .tailscale: Paint.shared
        case .everyone: Paint.open
        case .local: nil
        }
    }
}

extension PageLink {
    var label: String {
        switch kind {
        case .tailscale: "Tailscale"
        case .everyone: "公開"
        case .local: "localhost:\(port)"
        }
    }
    var help: String {
        switch kind {
        case .tailscale: "\(url)\n你裝了 Tailscale 的手機和電腦都打得開"
        case .everyone: "\(url)\n網路上任何人都打得開"
        case .local: "\(url)\n只有這台電腦打得開"
        }
    }
}

extension Page {
    var offlineText: String { isUnresponsive ? "無回應" : "未啟動" }
    var subtitle: String {
        var parts: [String] = []
        if let project, project.caseInsensitiveCompare(title) != .orderedSame { parts.append(project) }
        switch note {
        case .hidden: parts.append("你隱藏的")
        case .app(let name): parts.append(name == title ? "這個 App 自己開的" : "\(name) 自己開的")
        case .temporary: parts.append("臨時開的，網址會變")
        case nil: break
        }
        if !isRunning { parts.insert(offlineText, at: 0) }
        return parts.joined(separator: "，")
    }
}

/// A link, drawn as the number plate beside a door. The number is the one in its address.
/// Blue is a Tailscale address, orange a public one, plain is localhost.
struct Plate: View {
    let link: PageLink
    var isCompact = false
    /// Nothing answers behind an unlit plate: the program is not running, or Tailscale is off.
    var isLit = true
    var viaPeer = false
    let action: () -> Void
    @State private var isHovering = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: isCompact ? 5 : 7, style: .continuous) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: isCompact ? 3 : 5) {
                if link.kind == .everyone {
                    Image(systemName: "globe").font(.caption)
                    if !isCompact { Text("公開").font(.callout.weight(.medium)) }
                } else if !isCompact {
                    Text(link.kind == .tailscale ? "Tailscale" : viaPeer ? "配對" : "本機").font(.callout)
                } else if viaPeer {
                    Image(systemName: "arrow.left.arrow.right").font(.caption2)
                }
                // Room for the longest number there is, so that the plates line up down the list.
                Text(verbatim: "00000").hidden().overlay(alignment: .trailing) { Text(verbatim: String(link.port)).fixedSize() }
                    .font(.system(size: isCompact ? 11.5 : 12.5, weight: .medium, design: .rounded)).monospacedDigit()
            }
            .padding(.horizontal, isCompact ? 6 : 8)
            .frame(height: isCompact ? 20 : 26)
            .foregroundStyle(ink)
            .background(fill, in: shape)
            .overlay {
                if !isLit {
                    shape.strokeBorder(.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PlateStyle())
        .disabled(!isLit)
        .onHover { isHovering = $0 }
    }

    private var ink: AnyShapeStyle {
        if !isLit { return AnyShapeStyle(.secondary) }
        if link.kind == .everyone { return AnyShapeStyle(.white) }
        if link.kind == .tailscale { return AnyShapeStyle(Color(light: 0x195BB6, dark: 0x83BAFF)) }
        return AnyShapeStyle(.secondary)
    }

    private var fill: AnyShapeStyle {
        if !isLit { return AnyShapeStyle(.clear) }
        if link.kind == .everyone { return AnyShapeStyle(Paint.open) }
        return AnyShapeStyle((link.kind.paint ?? Color.primary).opacity(isHovering ? 0.14 : link.kind == .tailscale ? 0.08 : 0.04))
    }
}

private struct PlateStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

/// The plate without a number, beside the name of a group: it shows what the color of a plate stands for.
struct PlateMark: View {
    let kind: PageLink.Kind
    var isCompact = false

    var body: some View {
        Image(systemName: kind.symbol).font(.system(size: isCompact ? 8.5 : 11, weight: .semibold))
            .foregroundStyle(kind.paint == nil ? AnyShapeStyle(.primary.opacity(0.85)) : AnyShapeStyle(.white))
            .frame(width: isCompact ? 22 : 30, height: isCompact ? 15 : 20)
            .background(kind.paint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary.opacity(0.09)), in: .rect(cornerRadius: isCompact ? 4 : 6, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension NSImage {
    @MainActor private static let fills = NSCache<NSImage, NSNumber>()

    /// True when the picture reaches all four edges of its square. Such a picture is a whole icon already,
    /// so it becomes the tile itself; a loose shape is put on a white tile instead.
    @MainActor var fillsItsSquare: Bool {
        if let known = Self.fills.object(forKey: self) { return known.boolValue }
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var answer = false
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let picture = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            let middle = side / 2, far = side - 1
            answer = [(middle, 0), (middle, far), (0, middle), (far, middle)].allSatisfy { bytes[($0.1 * side + $0.0) * 4 + 3] > 230 }
        }
        Self.fills.setObject(NSNumber(value: answer), forKey: self)
        return answer
    }
}

/// The page's own icon, or the first letter of its name.
struct PageIcon: View {
    let page: Page
    let image: NSImage?
    var size: CGFloat = 34

    private static let tints: [Color] = [
        Color(light: 0x1767D9, dark: 0x6CA8FF), Color(light: 0x4B4FCF, dark: 0x9A9DFF), Color(light: 0x8B3FC4, dark: 0xC58BF0),
        Color(light: 0xC2337A, dark: 0xF080B4), Color(light: 0xC8451A, dark: 0xFF9466), Color(light: 0x2E7D4F, dark: 0x6FCB93),
        Color(light: 0x0E7C86, dark: 0x5CC8D4),
    ]
    private var tint: Color { Self.tints[page.title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % Self.tints.count] }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        Group {
            if let image {
                let whole = image.fillsItsSquare
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .padding(whole ? 0 : size * 0.14)
                    .frame(width: size, height: size)
                    .background(whole ? Color.clear : .white)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
            } else {
                // A quiet tile, so that a letter does not shout louder than a real icon next to it.
                Text(page.title.prefix(1).uppercased()).font(.system(size: size * 0.5, weight: .semibold, design: .rounded)).foregroundStyle(tint)
                    .frame(width: size, height: size)
                    .background(tint.opacity(0.15), in: shape)
                    .overlay { shape.strokeBorder(tint.opacity(0.2), lineWidth: 0.5) }
            }
        }
        .saturation(page.isRunning ? 1 : 0)
        .opacity(page.isRunning ? 1 : 0.5)
        .accessibilityHidden(true)
    }
}

struct NewBadge: View {
    var body: some View {
        Text("新").font(.caption2.weight(.bold)).foregroundStyle(Paint.lightInk)
            .padding(.horizontal, 6).padding(.vertical, 1.5).background(Paint.light, in: .capsule)
    }
}

struct PageRow: View {
    @Environment(Store.self) private var store
    let page: Page
    var isCompact = false
    @Environment(\.openWindow) private var openWindow
    @State private var isHovering = false
    private var expanded: Bool { !isCompact && store.navigation.expanded == page.libraryKey }
    private var canPreview: Bool {
        previewing && !isCompact && hoverPreview && page.group != .other && page.isRunning
            && store.navigation.expanded == nil && store.navigation.section == .sites
    }
    @AppStorage("hoverPreview") private var hoverPreview = true
    @State private var showQR = false
    @State private var previewing = false
    @State private var token = UUID()
    @State private var prompt: Prompt?
    @State private var answer = ""
    @State private var reviewed: Service?

    private var viaPeer: Bool { page.isRemote && page.group == .local }
    private var hint: String {
        if viaPeer { return "透過已配對的 Mac 打開 localhost:\(page.links.first?.port ?? 0)" }
        return store.mainLink(page)?.url ?? ""
    }

    /// The one question this row is asking.
    private enum Prompt {
        case rename, move(PageLink), close(PageLink), stop, stuck, trouble(String)
    }

    var body: some View {
        HStack(spacing: isCompact ? 8 : 10) {
            Button {
                previewing = false
                if isCompact {
                    store.favoritesOnly = false
                    store.navigation.show(page)
                    openWindow(id: "main"); NSApp.activate()
                } else { store.navigation.toggle(page) }
            } label: {
                HStack(spacing: isCompact ? 9 : 12) {
                    PageIcon(page: page, image: page.localPort.flatMap { store.icons[$0] }, size: isCompact ? 26 : 29)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(page.title).font(isCompact ? .body : .system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.tail)
                            if store.library.favorite(page) && page.group != .other {
                                Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange)
                            }
                            if expanded {
                                Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                            if store.unread.contains(page.id) { NewBadge() }
                        }
                        if !page.isRunning {
                            Text(page.offlineText + (store.library.pinned(page) ? " · " + store.origin(page) : ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else if store.library.pinned(page) && page.group != .other {
                            Text(store.origin(page)).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                        } else if !page.subtitle.isEmpty && page.group == .other {
                            Text(page.subtitle).font(isCompact ? .caption : .callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(page.isRunning ? Color.primary : Color.secondary)
            .accessibilityLabel("\(expanded ? "收合" : "展開") · \(page.title)" + (page.isRunning ? "" : " · " + page.offlineText))
            .keyboardShortcut(expanded ? .cancelAction : nil)
            .onChange(of: expanded) { previewing = false }
            .onHover { previewing = $0 }
            .task(id: canPreview) {
                guard canPreview else {
                    HoverWindow.shared.close(token); return
                }
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                HoverWindow.shared.show(page, store: store, token: token)
            }
            .onDisappear { HoverWindow.shared.close(token) }
            .accessibilityHint("檢視專案資訊與服務管理。點右側連接埠開啟網站。")

            HStack(spacing: 4) {
                if page.group != .other { CopyButton(page: page) }
                if !isCompact {
                    Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22).contentShape(.rect) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("\(page.title)的更多動作")
                }
            }
            .opacity(isHovering ? 1 : 0)
            .popover(isPresented: $showQR) { CodeCard(page: page).environment(store) }

            HStack(spacing: isCompact ? 4 : 6) {
                ForEach(page.links) { link in
                    Plate(link: link, isCompact: isCompact, isLit: page.isRunning && (link.kind != .tailscale || store.tailscale == .connected), viaPeer: viaPeer) {
                        store.open(link, of: page)
                    }
                    .help(viaPeer ? hint : link.help)
                    .accessibilityLabel(viaPeer ? hint : "用\(link.label)打開\(page.title)")
                }
            }
        }
        .saturation(page.isRunning ? 1 : 0)
        .padding(.horizontal, isCompact ? 8 : 10).padding(.vertical, isCompact ? 5 : 7)
        .background(.primary.opacity(isHovering ? 0.06 : 0), in: .rect(cornerRadius: 10, style: .continuous))
        .onHover { isHovering = $0 }
        .onChange(of: showQR) { if showQR { HoverWindow.shared.close(token) } }
        .contextMenu { actions }
        .alert(question, isPresented: Binding { prompt != nil } set: { if !$0 { prompt = nil } }, presenting: prompt) { prompt in
            switch prompt {
            case .rename:
                TextField("名字", text: $answer)
                Button("改好了") { store.rename(page, to: answer) }
                Button("取消", role: .cancel) {}
            case .move(let link):
                TextField("數字", text: $answer)
                Button("改好了") {
                    // Anything that is not a number becomes 0, which the store turns down in words.
                    let port = Int(answer.trimmingCharacters(in: .whitespaces)) ?? 0
                    Task { if let trouble = await store.move(link, to: port) { self.prompt = .trouble(trouble) } }
                }
                Button("取消", role: .cancel) {}
            case .close(let link):
                Button("關掉網址", role: .destructive) {
                    Task { if let trouble = await store.unshare(link) { self.prompt = .trouble(trouble) } }
                }
                Button("取消", role: .cancel) {}
            case .stop:
                Button("關掉", role: .destructive) { stop(force: false) }
                Button("取消", role: .cancel) {}
            case .stuck:
                Button("強制關掉", role: .destructive) { stop(force: true) }
                Button("先不管", role: .cancel) {}
            case .trouble:
                Button("好") {}
            }
        } message: { Text(detail($0)) }
    }

    private var question: String {
        switch prompt {
        case .rename: "改名字"
        case .move: "改網址的數字"
        case .close: "關掉這個網址？"
        case .stop: "關掉「\(page.title)」？"
        case .stuck: "「\(page.title)」還沒停下來"
        case .trouble(let text): text
        case nil: ""
        }
    }

    private func detail(_ prompt: Prompt) -> String {
        switch prompt {
        case .rename: "只改這裡顯示的名字。清空就會用回網頁自己的標題。"
        case .move(let link):
            "\(link.url)\n現在是 \(link.port)。改了以後，舊的網址就打不開了。"
                + (link.kind == .everyone ? "公開的網址只能用 443、8443 或 10000。" : "")
        case .close(let link):
            "\(link.url)\n\(link.kind == .everyone ? "網路上的人" : "你的手機和其他電腦")會打不開。程式不會停，這台電腦用 localhost 還是打得開。"
        case .stop:
            "會停止「\(reviewed?.title ?? page.title)」及其所有連接埠（\(reviewed?.portText ?? "")）。"
        case .stuck: "它可能還在收尾，或是有別的程式又把它開起來了。強制關掉的話，它來不及存檔。"
        case .trouble: ""
        }
    }

    private func stop(force: Bool) {
        Task {
            guard let reviewed else { return }
            let result = await store.manager.execute(reviewed, action: .stop, force: force)
            switch result {
            case .stopped: break
            case .stillRunning: prompt = .stuck
            default: prompt = .trouble(result.text)
            }
            store.refresh()
        }
    }

    @ViewBuilder private var actions: some View {
        if page.group != .other {
            LibraryActions(page: page, showQR: $showQR)
            Divider()
        }
        if viaPeer {
            Button("複製網址", systemImage: "doc.on.doc") { store.copyPage(page) }.disabled(!page.isRunning)
            Button("透過配對裝置打開", systemImage: "arrow.up.forward.app") {
                if let link = page.links.first { store.open(link, of: page) }
            }.disabled(!page.isRunning)
        } else {
            ForEach(page.links) { link in
                Button("複製 \(link.label) 網址", systemImage: "doc.on.doc") { store.copy(link) }
            }
            if !page.isRemote { localActions }
        }
    }

    @ViewBuilder private var localActions: some View {
        Divider()
        Button("改名字", systemImage: "pencil") { answer = page.title; prompt = .rename }
        if page.note == .hidden {
            Button("不要隱藏", systemImage: "eye") { store.setHidden(page, false) }
        } else {
            Button("隱藏", systemImage: "eye.slash") { store.setHidden(page, true) }
        }
        let shared = page.links.filter { store.address($0) != nil && store.canChange($0) }
        let item = store.manager.forPage(page)
        if !shared.isEmpty || item != nil { Divider() }
        ForEach(shared) { link in
            // Only an address that Tailscale can be told how to make again can move.
            if store.address(link)?.target != nil {
                Button("改 \(link.label) 網址的數字…", systemImage: "number") { answer = "\(link.port)"; prompt = .move(link) }
            }
            Button("關掉 \(link.label) 網址…", systemImage: "minus.circle") { prompt = .close(link) }
        }
        if let item, store.manager.allowed(item) {
            Button("停止服務…", systemImage: "stop.circle", role: .destructive) { reviewed = item; prompt = .stop }
        }
    }
}

/// What stands in the way right now, each with a button that leads to the fix.
struct Notices: View {
    @Environment(Store.self) private var store

    var body: some View {
        switch store.tailscale {
        case .connected: EmptyView()
        case .off:
            notice("Tailscale 沒有連線，先用 localhost 打開。", "wifi.slash", "打開 Tailscale") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
            }
        case .notInstalled: notice("這台電腦沒有裝 Tailscale，只列出 localhost。", "wifi.slash")
        }
        if let problem = store.pairing.error {
            notice(problem, "network.slash", "重試") { store.refresh() }
        }
        if let reason = store.shortcutWarning { notice(reason, "keyboard") }
        if store.messagesAreOff {
            notice("通知還沒打開，有新頁面不會跳出來。", "bell.slash", "去打開") { Notifier.openSettings() }
        }
    }

    private func notice(_ text: String, _ symbol: String, _ button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(.orange).frame(width: 22)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let button { Button(button, action: action).fixedSize() }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(.orange.opacity(0.13), in: .rect(cornerRadius: 12, style: .continuous))
    }
}

struct SettingsMenu: View {
    @AppStorage("hoverPreview") private var hoverPreview = true
    @Environment(Store.self) private var store
    var body: some View {
        @Bindable var store = store
        SectionCommand(store: store, section: .sites)
        SectionCommand(store: store, section: .projects)
        SectionCommand(store: store, section: .services)
        Divider()
        Picker("全域搜尋快捷鍵", selection: $store.shortcut) {
            ForEach(QuickSearch.choices.indices, id: \.self) { i in Text(QuickSearch.choices[i]).tag(i) }
        }
        Toggle("懸停預覽網頁", isOn: $hoverPreview)
        Divider()
        Toggle("新的 localhost 頁面也通知我", isOn: $store.notifiesLocal)
        Toggle("開機後自動打開", isOn: Binding { store.opensAtLogin } set: { store.setOpensAtLogin($0) })
    }
}

/// The main window: every page, with all its links.
struct PortalWindow: View {
    @Environment(Store.self) private var store
    @AppStorage("gallery") private var gallery = false
    @AppStorage("showsOther") private var showsOther = false

    var body: some View {
        @Bindable var store = store
        @Bindable var navigation = store.navigation
        let section = navigation.section
        Group {
            switch section {
            case .sites: homepage
            case .projects: HistoryView()
            case .services: ManagementView()
            }
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 405, idealHeight: 620)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in HoverWindow.shared.close() }
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if section != .sites {
                    Button("回到網站", systemImage: "chevron.left") { store.navigation.visit(.sites) }
                        .help("回到網站（⌘1）")
                }
                SectionMenu()
            }
            if section == .sites {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("快速搜尋", systemImage: "magnifyingglass") { store.launchSearch() }
                        .keyboardShortcut("f").help("快速搜尋（⌘F）")
                    Toggle(isOn: $store.favoritesOnly) { Label("我的最愛", systemImage: store.favoritesOnly ? "star.fill" : "star") }
                        .help("只看我的最愛")
                    Button(gallery ? "清單" : "縮圖", systemImage: gallery ? "list.bullet" : "square.grid.2x2") {
                        HoverWindow.shared.close()
                        gallery.toggle()
                    }.help(gallery ? "切換為清單" : "切換為縮圖")
                    Button("裝置配對", systemImage: "link") { store.showsDevices = true }
                        .labelStyle(.iconOnly).help("配對與管理 Tailscale 裝置")
                    Menu("設定", systemImage: "gearshape") {
                        Button("重新整理", systemImage: "arrow.clockwise") { store.refresh() }
                            .keyboardShortcut("r")
                        Divider()
                        SettingsMenu()
                    }.menuIndicator(.hidden)
                }
            }
        }
        .sheet(item: $navigation.review) { request in
            ReviewSheet(items: [request.item], action: request.action, center: store.manager)
        }
        .sheet(isPresented: $store.showsDevices) { DevicesView().environment(store) }
        .alert(store.problem ?? "", isPresented: Binding { store.problem != nil } set: { if !$0 { store.problem = nil } }) { Button("好") {} }
        .onDisappear { store.markAllRead(); store.navigation.collapse() }
    }

    private var homepage: some View {
        let keys = (store.visible + (showsOther && !gallery && !store.favoritesOnly ? store.pages(in: .other) : [])).map(\.libraryKey)
        return ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Notices()
                    if gallery {
                        Gallery()
                    } else {
                        PortalList(showsOther: $showsOther)
                    }
                }.padding(.horizontal, 18).padding(.vertical, 16)
            }
            .onChange(of: keys, initial: true) { store.navigation.reconcile(keys) }
            .task(id: Reveal(key: store.navigation.expanded, gallery: gallery, pins: store.pinned.map(\.id))) {
                guard let key = store.navigation.expanded else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(key)
            }
            .alert("網站資訊", isPresented: Binding(get: { store.history.error != nil || store.manager.issue != nil }, set: { if !$0 { store.history.error = nil; store.manager.issue = nil } })) {
                Button("好") { store.history.error = nil; store.manager.issue = nil }
            } message: { Text(store.history.error ?? store.manager.issue ?? "") }
        }
    }
    private struct Reveal: Equatable {
        let key: String?
        let gallery: Bool
        let pins: [String]
    }
}

struct LocalHeading: View {
    @Environment(Store.self) private var store
    let empty: Bool
    var compact = false
    private var message: String {
        if !store.isReady { return "檢查中…" }
        if store.pinned.contains(where: { !$0.isRemote }) { return "已列在釘選區" }
        if !compact && store.favoritesOnly { return "沒有本機最愛" }
        return "目前沒有網站"
    }
    var body: some View {
        HStack {
            Label("這台 Mac", systemImage: "laptopcomputer")
                .font(compact ? .caption.bold() : .headline).accessibilityAddTraits(.isHeader)
            Spacer()
            if empty { Text(message).font(.callout).foregroundStyle(.secondary) }
        }.padding(.horizontal, compact ? 8 : 12).frame(height: 26)
    }
}

struct PortalList: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showsOther: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !store.pinned.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("已釘選", systemImage: "pin.fill").font(.headline).padding(.leading, 16)
                    card(store.pinned)
                }
            }
            let local = (store.pages(in: .tailscale) + store.pages(in: .local)).filter { !store.library.pinned($0) && (!store.favoritesOnly || store.library.favorite($0)) }
            VStack(alignment: .leading, spacing: 5) {
                LocalHeading(empty: local.isEmpty)
                if !local.isEmpty { card(local) }
            }
            if store.pairing.paired.isEmpty && store.pairing.listening {
                Button("配對另一台 Mac", systemImage: "plus.circle") { store.showsDevices = true }
                    .buttonStyle(.borderless).padding(.leading, 16)
            }
            ForEach(store.pairing.paired.filter { peer in
                !store.favoritesOnly || store.visible.contains { $0.sourceID == peer.id && !store.library.pinned($0) }
            }) { device in
                let pages = store.visible.filter { $0.sourceID == device.id && !store.library.pinned($0) }
                if !pages.isEmpty || store.pairing.remote[device.id]?.isEmpty != false {
                    VStack(alignment: .leading, spacing: 5) {
                        PeerHeader(device: device)
                        if !pages.isEmpty { card(pages) }
                    }
                }
            }
            let other = store.favoritesOnly ? [] : store.pages(in: .other)
            if !other.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button { withAnimation(reduceMotion ? nil : .snappy) { showsOther.toggle() } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(showsOther ? 90 : 0)).frame(width: 30, height: 20)
                            Text("其他 \(other.count) 個").font(.headline)
                            Text("臨時的、別的 App 開的、你隱藏的").font(.callout)
                        }
                        .foregroundStyle(.secondary).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.leading, 16)
                    if showsOther { card(other) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A page that starts or stops slides in or out, so the eye can follow what changed.
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: store.pages.map(\.id))
    }

    private func card(_ pages: [Page]) -> some View {
        VStack(spacing: 0) {
            ForEach(pages) { page in
                let expanded = store.navigation.expanded == page.libraryKey
                VStack(spacing: 0) {
                    PageRow(page: page)
                    if expanded { PagePanel(page: page).id(page.libraryKey + "-panel") }
                }
                .background(expanded ? Color(nsColor: .controlBackgroundColor) : .clear, in: .rect(cornerRadius: 11))
                .id(page.libraryKey)
            }
        }
            .padding(5)
            .background(Paint.card, in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// The small list under the menu bar icon.
struct MenuPanel: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Notices()
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    let pins = store.allPages.filter { $0.group != .other && store.library.pinned($0) }
                    if !pins.isEmpty {
                        Label("已釘選", systemImage: "pin.fill").font(.caption.bold()).foregroundStyle(.secondary).frame(height: 26)
                        ForEach(pins) { PageRow(page: $0, isCompact: true).frame(height: 44) }
                    }
                    if !store.pages.contains(where: { $0.group != .other && !store.library.pinned($0) }) {
                        LocalHeading(empty: true, compact: true)
                    }
                    group("Tailscale · 這台 Mac", .tailscale, .tailscale)
                    group("localhost · 這台 Mac", .local, .local)
                    ForEach(store.pairing.paired) { device in
                        PeerHeader(device: device, compact: true)
                        ForEach((store.pairing.remote[device.id] ?? []).filter { !store.library.pinned($0) }) { PageRow(page: $0, isCompact: true).frame(height: 44) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(560, height))
            Divider()
            HStack {
                Button("打開入口", systemImage: "macwindow") { store.navigation.visit(.sites); openWindow(id: "main"); NSApp.activate() }
                Spacer()
                Button("搜尋", systemImage: "magnifyingglass") { store.launchSearch() }.labelStyle(.iconOnly)
                Button("裝置配對") { openWindow(id: "main"); NSApp.activate(); store.showsDevices = true }
                Menu { SettingsMenu(); Divider(); Button("結束入口") { NSApp.terminate(nil) } } label: { Image(systemName: "gearshape") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("設定")
            }
            .padding(.horizontal, 8)
        }
        .padding(10).frame(width: 360)
        .onDisappear { store.markAllRead() }
    }

    /// A scroll view in a menu bar panel has no height of its own, so it is worked out from the rows.
    private var height: CGFloat {
        let local = [Page.Group.tailscale, .local].map { store.pages(in: $0).count }.filter { $0 > 0 }
        return max(40, CGFloat(local.reduce(0,+) + store.pairing.count) * 45 + CGFloat(max(1, local.count) + store.pairing.paired.count + (store.pinned.isEmpty ? 0 : 1)) * 32)
    }

    @ViewBuilder private func group(_ title: String, _ group: Page.Group, _ kind: PageLink.Kind, peer: String? = nil) -> some View {
        let pages = store.pages(in: group).filter { !store.library.pinned($0) }
        if !pages.isEmpty {
            HStack(spacing: 6) {
                if peer != nil && kind == .local {
                    Image(systemName: "arrow.left.arrow.right").frame(width: 22)
                } else { PlateMark(kind: kind, isCompact: true) }
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .frame(height: 26).padding(.horizontal, 8).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ForEach(pages) { PageRow(page: $0, isCompact: true).frame(height: 44) }
        }
    }
}
