import Carbon.HIToolbox
import PortalCore
import SwiftUI

private final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); orderOut(nil) }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

@MainActor final class QuickSearch {
    static let choices = ["⌥ 空白鍵", "⌃⌥ 空白鍵", "⌘⇧K", "停用"]
    private let panel = SearchPanel(contentRect: NSRect(x: 0, y: 0, width: 586, height: 394),
                                    styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
    private var keyRef: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private weak var store: Store?
    private static let signature: OSType = 0x5072544C
    func install(_ store: Store) {
        self.store = store
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        store.launchSearch = { [weak self] in self?.show() }
        store.registerShortcut = { [weak self] in self?.register() }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            guard let event, let user else { return OSStatus(eventNotHandledErr) }
            var code = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &code) == noErr,
                  code.signature == 0x5072544C, code.id == 1 else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                Unmanaged<QuickSearch>.fromOpaque(user).takeUnretainedValue().show()
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        register()
    }
    private func register() {
        if let keyRef { UnregisterEventHotKey(keyRef); self.keyRef = nil }
        guard let store else { return }
        store.shortcutWarning = nil
        let keys = [(kVK_Space, optionKey), (kVK_Space, controlKey | optionKey), (kVK_ANSI_K, cmdKey | shiftKey)]
        guard keys.indices.contains(store.shortcut) else { return }
        let (key, modifiers) = keys[store.shortcut]
        let code = EventHotKeyID(signature: Self.signature, id: 1)
        if handler == nil || RegisterEventHotKey(UInt32(key), UInt32(modifiers), code, GetApplicationEventTarget(), 0, &keyRef) != noErr {
            store.shortcutWarning = "\(Self.choices[store.shortcut]) 無法使用，請在設定中更換快捷鍵。"
        }
    }
    func stop() {
        if let keyRef { UnregisterEventHotKey(keyRef) }
        if let handler { RemoveEventHandler(handler) }
        panel.orderOut(nil)
    }
    func show() {
        guard let store else { return }
        if panel.isKeyWindow { panel.orderOut(nil); return }
        HoverWindow.shared.close()
        panel.makeFirstResponder(nil)
        let view = SearchView(close: { [weak panel] in panel?.orderOut(nil) }).environment(store)
        panel.contentView = NSHostingView(rootView: view)
        let rect = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameOrigin(.init(x: rect.midX - 293, y: rect.minY + max(0, (rect.height - 394) * 0.64)))
        panel.makeKeyAndOrderFront(nil)
        // The field editor from a previous invocation can still own the key window.
        // Resolve the current field only after SwiftUI has attached the new content.
        DispatchQueue.main.async { [weak panel] in
            guard let panel, panel.isVisible, let content = panel.contentView else { return }
            @MainActor func input(in view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable { return field }
                for child in view.subviews {
                    if let field = input(in: child) { return field }
                }
                return nil
            }
            if let field = input(in: content), field.currentEditor() == nil {
                panel.makeFirstResponder(field)
            }
        }
    }
}

private struct SearchView: View {
    let close: () -> Void
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var index = 0

    private func choose(_ page: Page) {
        guard page.isRunning, let link = store.mainLink(page) else { return }
        close()
        store.open(link, of: page)
    }

    var body: some View {
        let rows = store.results(query)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜尋網站、專案、裝置或連接埠", text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if let page = rows[safe: index] { choose(page) } }
                    .onKeyPress(.downArrow) { index = min(index + 1, max(rows.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
                    .onChange(of: query) { index = 0 }
                    .onChange(of: rows.map(\.id)) { index = min(index, max(rows.count - 1, 0)) }
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("關閉搜尋")
            }.font(.system(size: 19)).padding(18)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, page in
                            Button { choose(page) } label: {
                                HStack(spacing: 10) {
                                    PageIcon(page: page, image: page.localPort.flatMap { store.icons[$0] }, size: 29)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(page.title).font(.body.weight(.medium)).lineLimit(1)
                                        Text([store.origin(page), page.project].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if store.library.pinned(page) { Image(systemName: "pin.fill").foregroundStyle(.tint) }
                                    if store.library.favorite(page) { Image(systemName: "star.fill").foregroundStyle(.orange) }
                                    if !page.isRunning { Text(page.offlineText).foregroundStyle(.secondary) }
                                    Text(page.links.map { String($0.port) }.joined(separator: " · ")).monospacedDigit()
                                }.padding(.horizontal, 10).frame(height: 45).contentShape(.rect)
                            }
                            .buttonStyle(.plain).disabled(!page.isRunning).id(i)
                            .background(Color.accentColor.opacity(i == index ? 0.17 : 0), in: .rect(cornerRadius: 9))
                        }
                    }.padding(8)
                }
                .overlay {
                    if rows.isEmpty { ContentUnavailableView("找不到網頁", systemImage: "magnifyingglass") }
                }
                .onChange(of: index) { proxy.scrollTo(index) }
                .onChange(of: query) { proxy.scrollTo(0, anchor: .top) }
            }
            Divider()
            HStack {
                Text("\(rows.count) 個頁面")
                Spacer()
                Text("↑ ↓ 選取　　 ↩ 開啟　　 esc 關閉")
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 34)
        }
        .frame(width: 586, height: 394)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.12)))
        .onExitCommand(perform: close)
        .task {
            await Task.yield()
            if !Task.isCancelled { focused = true }
        }
    }
}
