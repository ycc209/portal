#if DEBUG
import SwiftUI

/// `PORTAL_SNAPSHOT=/some/folder` saves pictures of the window and the menu bar panel, then quits. Only in debug builds.
@MainActor
enum Snapshot {
    static func runIfAsked(_ store: Store) -> Bool {
        guard let folder = ProcessInfo.processInfo.environment["PORTAL_SNAPSHOT"] else { return false }
        NSApp.setActivationPolicy(.accessory)
        store.onNew = { for page in $0 { print("NEW", page.title, page.links.first?.url ?? "") } }
        store.start()
        Task {
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["PORTAL_WAIT"] ?? "") ?? 12))
            for dark in [false, true] {
                let name = dark ? "dark" : "light"
                save(PortalList(showsOther: .constant(true)).padding(.horizontal, 20).padding(.vertical, 16).frame(width: 700).environment(store), dark: dark, to: "\(folder)/window-\(name).png")
                save(MenuPanel().environment(store), dark: dark, to: "\(folder)/menu-\(name).png")
            }
            NSApp.terminate(nil)
        }
        return true
    }

    private static func save(_ view: some View, dark: Bool, to path: String) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
