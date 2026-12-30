import SwiftUI
import PortalCore

enum PortalSection: String, CaseIterable {
    case sites = "網站", projects = "專案紀錄", services = "服務管理"
    var symbol: String {
        switch self {
        case .sites: "rectangle.stack"
        case .projects: "clock.arrow.circlepath"
        case .services: "gauge.with.dots.needle.50percent"
        }
    }
}

enum PanelTab: String, CaseIterable { case project = "專案資訊", service = "服務管理" }

/// Exactly one selection across all devices, pins, filters and view modes.
@Observable @MainActor final class PortalNavigation {
    private(set) var section: PortalSection = .sites
    private(set) var expanded: String?
    var tab: PanelTab = .project
    var source: String?
    struct Review: Identifiable {
        let item: Service
        let action: ServiceAction
        var id: UUID { item.id }
    }
    var review: Review?

    func visit(_ section: PortalSection) {
        self.section = section
        HoverWindow.shared.close()
    }
    func toggle(_ page: Page) {
        if expanded == page.libraryKey { collapse() } else { show(page) }
    }
    func show(_ page: Page, tab: PanelTab = .project) {
        visit(.sites)
        self.tab = tab
        expanded = page.libraryKey
    }
    func collapse() { expanded = nil; HoverWindow.shared.close() }
    func reconcile(_ keys: [String]) {
        if let expanded, !keys.contains(expanded) { collapse() }
    }
}

struct SectionCommand: View {
    @Environment(\.openWindow) private var openWindow
    let store: Store
    let section: PortalSection
    var body: some View {
        Button(section.rawValue, systemImage: section.symbol) {
            store.navigation.visit(section)
            openWindow(id: "main")
            NSApp.activate()
        }
    }
}

struct SectionMenu: View {
    @Environment(Store.self) private var store
    var body: some View {
        let current = store.navigation.section
        Menu {
            Picker("切換檢視", selection: Binding(get: { current }, set: { store.navigation.visit($0) })) {
                ForEach(PortalSection.allCases, id: \.self) { section in
                    Label(section.rawValue, systemImage: section.symbol).tag(section)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            Text(current.rawValue)
        }.fixedSize().help("切換網站、專案紀錄和服務管理")
    }
}

struct SourceMenu: View {
    @Environment(Store.self) private var store
    @Binding var device: String
    var body: some View {
        let peers = store.pairing.paired
        let name = peers.first { $0.id == device }?.name ?? "這台 Mac"
        Menu {
            Picker("來源裝置", selection: $device) {
                Text("這台 Mac").tag("")
                ForEach(peers) { peer in Text(peer.name).tag(peer.id) }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            Text(name).lineLimit(1).truncationMode(.tail)
        }.frame(maxWidth: 128).help("來源裝置 · " + name)
    }
}
