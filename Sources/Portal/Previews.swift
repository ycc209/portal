import SwiftUI
import WebKit
import PortalCore

/// Shared by gallery and hover. No browser cookies or disk cache, two loads at a time.
@MainActor @Observable final class PreviewPool {
    private(set) var revision = 0
    @ObservationIgnored private var cache: [String: (NSImage,Date)] = [:]
    @ObservationIgnored private var jobs: [String: UUID] = [:]
    @ObservationIgnored private var active = 0
    func prune(_ allowed: Set<String>) {
        cache = cache.filter { allowed.contains($0.key) && Date().timeIntervalSince($0.value.1) < 120 }
    }
    func refresh() { cache.removeAll(); revision += 1 }
    func image(_ page: Page, store: Store) async -> NSImage? {
        let key = page.libraryKey, generation = revision
        guard page.group != .other, page.isRunning else { return nil }
        while !Task.isCancelled && revision == generation {
            if let (image, date) = cache[key], Date().timeIntervalSince(date) < 55 { return image }
            if active < 2 && jobs[key] == nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        let owner = UUID()
        defer { store.pairing.finishPreview(page, owner: owner) }
        guard !Task.isCancelled, revision == generation, store.visible.contains(page),
              let url = store.resolved(page, preview: owner), let host = url.host(), ["http","https"].contains(url.scheme),
              ["localhost","127.0.0.1","::1"].contains(host) || host.hasSuffix(".ts.net") else { return nil }
        jobs[key] = owner; active += 1
        defer { active -= 1; jobs[key] = nil }
        let renderer = WebPreview()
        guard let image = await renderer.capture(url), !Task.isCancelled, revision == generation, store.visible.contains(page) else { return nil }
        if cache.count >= 32, let first = cache.min(by: { $0.value.1 < $1.value.1 }) { cache.removeValue(forKey: first.key) }
        store.history.savePicture(image, page: page)
        cache[key] = (image, .now)
        return image
    }
}

@MainActor private final class WebPreview: NSObject, WKNavigationDelegate {
    private var loaded = false
    private var failed = false
    private var origin: URL?
    private var web: WKWebView?
    private func sameOrigin(_ url: URL?) -> Bool {
        guard let url, let origin else { return false }
        return url.host() == origin.host() && url.scheme == origin.scheme && url.port == origin.port && url.user == nil && url.password == nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        sameOrigin(action.request.url) && action.targetFrame?.isMainFrame == true ? .allow : .cancel
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed = true }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true }

    func capture(_ url: URL) async -> NSImage? {
        origin = url
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        // Keep styles and scripts on the selected origin. Block connections to external assets.
        guard let scheme = url.scheme, let host = url.host() else { return nil }
        let authority = host.replacingOccurrences(of: ".", with: "\\.") + (url.port.map { ":\($0)" } ?? "")
        let rules: [[String:[String:String]]] = [
            ["trigger":["url-filter":".*"],"action":["type":"block"]],
            ["trigger":["url-filter":"^\(scheme)://\(authority)/"],"action":["type":"ignore-previous-rules"]],
            ["trigger":["url-filter":"^data:"],"action":["type":"ignore-previous-rules"]]
        ]
        guard let json = try? JSONEncoder().encode(rules),
              let rule = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: UUID().uuidString, encodedContentRuleList: String(decoding: json, as: UTF8.self)) else { return nil }
        config.userContentController.add(rule)
        defer { WKContentRuleListStore.default().removeContentRuleList(forIdentifier: rule.identifier) { _ in } }
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 640), configuration: config)
        web = view
        view.navigationDelegate = self
        defer { view.stopLoading(); view.navigationDelegate = nil; web = nil }
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        for _ in 0..<80 {
            if failed || Task.isCancelled { return nil }
            if loaded { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard loaded, sameOrigin(view.url), !Task.isCancelled else { return nil }
        try? await Task.sleep(for: .milliseconds(550))
        guard !Task.isCancelled, sameOrigin(view.url) else { return nil }
        let options = WKSnapshotConfiguration()
        options.afterScreenUpdates = false
        options.snapshotWidth = 480
        return try? await view.takeSnapshot(configuration: options)
    }
}

struct SitePicture: View {
    @Environment(Store.self) private var store
    let page: Page
    @State private var picture: NSImage?
    @State private var waiting = true
    var body: some View {
        Color(nsColor: .controlBackgroundColor)
            .aspectRatio(1.6, contentMode: .fit)
            .overlay {
                if let picture, page.isRunning {
                    Image(nsImage: picture).resizable().scaledToFit()
                } else if waiting && page.isRunning {
                    VStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在預覽…").font(.caption) }
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: page.isRunning ? "photo" : (page.isUnresponsive ? "clock" : "power")).font(.title2)
                        Text(page.isRunning ? "無法預覽，仍可開啟網頁" : (page.isUnresponsive ? "無回應，將自動重試" : "服務未啟動")).font(.callout)
                    }.foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: "\(page.libraryKey)|\(page.isRunning)|\(store.previews.revision)") {
                picture = nil
                waiting = true
                repeat {
                    guard page.isRunning else { waiting = false; return }
                    let result = await store.previews.image(page, store: store)
                    if Task.isCancelled { return }
                    picture = result
                    waiting = false
                    try? await Task.sleep(for: .seconds(60))
                } while !Task.isCancelled
            }
    }
}

@MainActor final class HoverWindow {
    static let shared = HoverWindow()
    private var panel: NSPanel?
    private var owner: UUID?
    func show(_ page: Page, store: Store, token: UUID) {
        guard NSApp.isActive else { return }
        close()
        owner = token
        let rect = NSRect(x: 0, y: 0, width: 360, height: 263)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView:
            VStack(spacing: 0) {
                SitePicture(page: page).frame(width: 360, height: 225)
                HStack { Text(page.title).fontWeight(.medium).lineLimit(1); Spacer(); Text(store.origin(page)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    .padding(.horizontal, 12).frame(height: 38)
            }.background(.regularMaterial).clipShape(.rect(cornerRadius: 12)).environment(store))
        let point = NSEvent.mouseLocation
        let bounds = NSScreen.screens.first { $0.frame.contains(point) }?.visibleFrame ?? .zero
        let x = point.x + 382 < bounds.maxX ? point.x + 20 : point.x - 380
        panel.setFrameOrigin(NSPoint(x: max(bounds.minX, x), y: max(bounds.minY, min(point.y - 140, bounds.maxY - rect.height))))
        self.panel = panel
        panel.orderFrontRegardless()
    }
    func close(_ token: UUID? = nil) {
        guard token == nil || owner == token else { return }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil; owner = nil
    }
}
