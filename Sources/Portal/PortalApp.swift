import PortalCore
import SwiftUI

@main
struct PortalApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("入口", id: "main") { PortalWindow().environment(delegate.store) }
            .defaultSize(width: 600, height: 620)
            .commands {
                CommandGroup(after: .newItem) {
                    SectionCommand(store: delegate.store, section: .sites).keyboardShortcut("1")
                    SectionCommand(store: delegate.store, section: .projects).keyboardShortcut("y")
                    SectionCommand(store: delegate.store, section: .services).keyboardShortcut("m", modifiers: [.command, .shift])
                }
            }
        MenuBarExtra {
            MenuPanel().environment(delegate.store)
        } label: {
            // The number shows how many new pages have not been looked at, also when messages are turned off.
            let new = delegate.store.unread.count
            Image(systemName: new > 0 ? "door.left.hand.open" : "door.left.hand.closed").accessibilityLabel("入口")
            if new > 0 { Text("\(new)") }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    private let notifier = Notifier()
    private let quickSearch = QuickSearch()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Snapshot.runIfAsked(store) { return }
        #endif
        store.onNew = { [notifier] in notifier.tell($0) }
        notifier.onOpen = { [store] in store.markRead($0) }
        store.onScan = { [store, notifier] in
            let off = await notifier.isOff()
            if store.messagesAreOff != off { store.messagesAreOff = off }
        }
        quickSearch.install(store)
        store.manager.onReminder = { [notifier] in notifier.remind($0) }
        notifier.start()
        store.start()
    }

    func applicationWillTerminate(_ notification: Notification) { quickSearch.stop(); store.pairing.stop() }

    /// Closing the window leaves the menu bar icon, which keeps watching.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
