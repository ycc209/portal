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
    var subtitle: String {
        var parts: [String] = []
        if let project, project.caseInsensitiveCompare(title) != .orderedSame { parts.append(project) }
        switch note {
        case .hidden: parts.append("你隱藏的")
        case .app(let name): parts.append(name == title ? "這個 App 自己開的" : "\(name) 自己開的")
        case .temporary: parts.append("臨時開的，網址會變")
        case nil: break
        }
        if !isRunning { parts.append("程式沒有在跑，現在打不開") }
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
                // In the small list the color says which kind it is. A public address always shows its globe.
                if viaPeer {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: isCompact ? 9 : 11, weight: .semibold))
                } else if !isCompact || link.kind == .everyone {
                    Image(systemName: link.kind.symbol).font(.system(size: isCompact ? 9 : 11, weight: .semibold))
                }
                if link.kind == .everyone, !isCompact { Text("公開").font(.system(size: 12, weight: .semibold)) }
                // Room for the longest number there is, so that the plates line up down the list.
                Text(verbatim: "00000").hidden().overlay(alignment: .trailing) { Text(verbatim: String(link.port)).fixedSize() }
                    .font(.system(size: isCompact ? 11.5 : 13, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .padding(.horizontal, isCompact ? 6 : 8)
            .frame(height: isCompact ? 20 : 26)
            .foregroundStyle(ink)
            .background(fill, in: shape)
            .overlay {
                if !isLit {
                    shape.strokeBorder(.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                } else if link.kind.paint != nil, !isCompact {
                    // The white line round an enamel number plate.
                    RoundedRectangle(cornerRadius: 5, style: .continuous).inset(by: 2).strokeBorder(.white.opacity(0.38), lineWidth: 0.75)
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
        return link.kind.paint == nil ? AnyShapeStyle(.primary.opacity(0.85)) : AnyShapeStyle(.white)
    }

    private var fill: AnyShapeStyle {
        if !isLit { return AnyShapeStyle(.clear) }
        guard let paint = link.kind.paint else { return AnyShapeStyle(.primary.opacity(isHovering ? 0.13 : 0.07)) }
        return AnyShapeStyle(paint.mix(with: .white, by: isHovering ? 0.12 : 0))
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
    @State private var isHovering = false
    @State private var prompt: Prompt?
    @State private var answer = ""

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
            Button { if let link = store.mainLink(page) { store.open(link, of: page) } } label: {
                HStack(spacing: isCompact ? 9 : 12) {
                    PageIcon(page: page, image: page.localPort.flatMap { store.icons[$0] }, size: isCompact ? 26 : 34)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(page.title).font(isCompact ? .body : .system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.tail)
                            if store.unread.contains(page.id) { NewBadge() }
                        }
                        if !page.subtitle.isEmpty {
                            Text(page.subtitle).font(isCompact ? .caption : .callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!page.isRunning)
            .help(hint)

            // A page that is not running keeps its plates, unlit: the address is still there to move or take down.
            HStack(spacing: isCompact ? 4 : 6) {
                ForEach(page.links) { link in
                    Plate(link: link, isCompact: isCompact, isLit: page.isRunning && (link.kind != .tailscale || store.tailscale == .connected), viaPeer: viaPeer) {
                        store.open(link, of: page)
                    }
                    .help(viaPeer ? hint : link.help)
                    .accessibilityLabel(viaPeer ? hint : "用\(link.label)打開\(page.title)")
                }
            }
            if !isCompact && !viaPeer {
                Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22).contentShape(.rect) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .opacity(isHovering ? 1 : 0.3)
                    .accessibilityLabel("\(page.title)的更多動作")
            }
        }
        .padding(.horizontal, isCompact ? 8 : 10).padding(.vertical, isCompact ? 5 : 7)
        .background(.primary.opacity(isHovering ? 0.06 : 0), in: .rect(cornerRadius: 10, style: .continuous))
        .onHover { isHovering = $0 }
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
            "會停掉 localhost:\(page.localPort ?? 0) 的程式\(store.program(page).map { "（\($0.command)）" } ?? "")。之後要用，得回原來的地方再開一次。"
        case .stuck: "它可能還在收尾，或是有別的程式又把它開起來了。強制關掉的話，它來不及存檔。"
        case .trouble: ""
        }
    }

    private func stop(force: Bool) {
        Task {
            switch await store.stop(page, force: force) {
            case .stopped: break
            case .stillRunning: prompt = .stuck
            case .changed: prompt = .trouble("這個位置已經換成別的程式了，所以沒有動它。")
            case .notAllowed: prompt = .trouble("關不掉：它不是你這個帳號開的。")
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if viaPeer {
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
        let shared = page.links.filter { store.address($0) != nil }
        if !shared.isEmpty || store.program(page) != nil { Divider() }
        ForEach(shared) { link in
            // Only an address that Tailscale can be told how to make again can move.
            if store.address(link)?.target != nil {
                Button("改 \(link.label) 網址的數字…", systemImage: "number") { answer = "\(link.port)"; prompt = .move(link) }
            }
            Button("關掉 \(link.label) 網址…", systemImage: "minus.circle") { prompt = .close(link) }
        }
        if store.program(page) != nil {
            Button("關掉這個頁面…", systemImage: "xmark.circle", role: .destructive) { prompt = .stop }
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
    @Environment(Store.self) private var store
    var body: some View {
        @Bindable var store = store
        Toggle("新的 localhost 頁面也通知我", isOn: $store.notifiesLocal)
        Toggle("開機後自動打開", isOn: Binding { store.opensAtLogin } set: { store.setOpensAtLogin($0) })
    }
}

/// The main window: every page, with all its links.
struct PortalWindow: View {
    @Environment(Store.self) private var store
    @AppStorage("showsOther") private var showsOther = false

    var body: some View {
        @Bindable var store = store
        ScrollView { PortalList(showsOther: $showsOther).padding(.horizontal, 20).padding(.vertical, 16) }
            .frame(minWidth: 560, idealWidth: 700, minHeight: 360, idealHeight: 800)
            .navigationSubtitle(store.isReady ? "\(store.pages.count { $0.group != .other } + store.pairing.count) 個頁面" : "")
            .toolbar {
                Button("裝置配對", systemImage: "link") { store.showsDevices = true }
                    .labelStyle(.titleAndIcon).help("配對與管理 Tailscale 裝置")
                Button("重新整理", systemImage: "arrow.clockwise") { store.refresh() }.keyboardShortcut("r").help("重新整理（⌘R）")
                Menu("設定", systemImage: "gearshape") { SettingsMenu() }
            }
            .sheet(isPresented: $store.showsDevices) { DevicesView().environment(store) }
            .alert(store.problem ?? "", isPresented: Binding { store.problem != nil } set: { if !$0 { store.problem = nil } }) { Button("好") {} }
            .onDisappear { store.markAllRead() }
    }
}

struct PortalList: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showsOther: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Notices()
            section("Tailscale", "這台 Mac", .tailscale, .tailscale)
            section("localhost", "這台 Mac", .local, .local)
            if store.pairing.paired.isEmpty && store.pairing.listening {
                Button("配對另一台 Mac", systemImage: "plus.circle") { store.showsDevices = true }
                    .buttonStyle(.borderless).padding(.leading, 16)
            }
            ForEach(store.pairing.paired) { device in
                VStack(alignment: .leading, spacing: 12) {
                    PeerHeader(device: device)
                    section("Tailscale", "", .tailscale, .tailscale, peer: device.id)
                    section("localhost", "透過配對連線開啟", .local, .local, peer: device.id)
                }
            }
            let other = store.pages(in: .other)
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
            if !store.isReady {
                ProgressView("正在找頁面…").frame(maxWidth: .infinity).padding(.top, 60)
            } else if store.pages.isEmpty && store.pairing.paired.isEmpty {
                ContentUnavailableView("現在沒有頁面", systemImage: "door.left.hand.closed", description: Text("開了新的 localhost 或 Tailscale 頁面，幾秒內就會出現在這裡。"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A page that starts or stops slides in or out, so the eye can follow what changed.
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: store.pages.map(\.id))
    }

    /// `kind` is the plate that this group's own address wears; its mark beside the name explains the color.
    @ViewBuilder private func section(_ title: String, _ detail: String, _ group: Page.Group, _ kind: PageLink.Kind, peer: String? = nil) -> some View {
        let pages = peer.map { id in (store.pairing.remote[id] ?? []).filter { $0.group == group } } ?? store.pages(in: group)
        if !pages.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if peer != nil && kind == .local {
                            Image(systemName: "arrow.left.arrow.right").frame(width: 30)
                        } else { PlateMark(kind: kind) }
                        Text(title).font(.title3.weight(.semibold))
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                    }
                    .fixedSize().accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    // The street the plates below stand in: this name and a plate's number make the whole address.
                    if kind != .local, let host = host(of: pages) {
                        Text(host).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            .help("這組服務在 Tailscale 上的主機名稱。後面接「:」和門牌上的數字，就是完整的網址。")
                    }
                }
                .padding(.leading, 16).padding(.trailing, 48)
                card(pages)
            }
        }
    }

    /// The one name all the Tailscale addresses share, if they do.
    private func host(of pages: [Page]) -> String? {
        let hosts = Set(pages.flatMap(\.links).filter { $0.kind != .local }.compactMap { URL(string: $0.url)?.host() })
        return hosts.count == 1 ? hosts.first : nil
    }

    private func card(_ pages: [Page]) -> some View {
        VStack(spacing: 0) { ForEach(pages) { PageRow(page: $0) } }
            .padding(6)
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
                    group("Tailscale · 這台 Mac", .tailscale, .tailscale)
                    group("localhost · 這台 Mac", .local, .local)
                    ForEach(store.pairing.paired) { device in
                        PeerHeader(device: device, compact: true)
                        ForEach(store.pairing.remote[device.id] ?? []) { PageRow(page: $0, isCompact: true).frame(height: 44) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(560, height))
            Divider()
            HStack {
                Button("打開入口", systemImage: "macwindow") { openWindow(id: "main"); NSApp.activate() }
                Spacer()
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
        return max(40, CGFloat(local.reduce(0,+) + store.pairing.count) * 45 + CGFloat(local.count + store.pairing.paired.count) * 32)
    }

    @ViewBuilder private func group(_ title: String, _ group: Page.Group, _ kind: PageLink.Kind, peer: String? = nil) -> some View {
        let pages = peer.map { id in (store.pairing.remote[id] ?? []).filter { $0.group == group } } ?? store.pages(in: group)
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
