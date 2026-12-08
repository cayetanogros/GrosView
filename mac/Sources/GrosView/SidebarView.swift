import SwiftUI

/// Folder tree. Favorites can be added, removed and reordered here; that edits the
/// shortcut list only. Changes to files and folders on disk happen in the grid.
struct SidebarView: View {
    let browser: Browser
    @State private var places = Self.places()
    /// The one highlighted row; the same folder can be on screen in several rows.
    @State private var selectedRow: SidebarRowID?

    var body: some View {
        List(selection: selection) {
            Section("Favoritos") {
                ForEach(browser.favorites.urls, id: \.path) { url in
                    FolderRow(url: url, section: .favorites, root: url.path, browser: browser)
                }
                .onMove { browser.favorites.move(fromOffsets: $0, toOffset: $1) }
                .dropDestination(for: URL.self) { urls, index in
                    // Reversed so several folders keep their order at the drop point.
                    for url in urls.reversed() { browser.favorites.add(url, at: index) }
                }
            }
            Section("Ubicaciones") {
                ForEach(places, id: \.path) { url in
                    FolderRow(url: url, section: .places, root: url.path, browser: browser)
                }
            }
        }
        .listStyle(.sidebar)
        // The folder changed from the grid, Cmd+Up or undo: highlight one fitting row.
        .onChange(of: browser.folder?.path, initial: true) { _, path in
            selectedRow = path.flatMap {
                SidebarRowID.row(
                    for: $0,
                    current: selectedRow,
                    favorites: browser.favorites.urls.map(\.path),
                    places: places.map(\.path)
                )
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            places = Self.places()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            places = Self.places()
        }
    }

    /// Cloud storage first, then disks, like Finder.
    private static func places() -> [URL] {
        Locations.cloud() + Locations.volumes()
    }

    private var selection: Binding<SidebarRowID?> {
        Binding(
            get: { selectedRow },
            set: { row in
                selectedRow = row
                if let row, row.path != browser.folder?.path { browser.open(URL(filePath: row.path)) }
            }
        )
    }
}

/// A sidebar row's identity. A folder can show up more than once (as a favorite and inside
/// another favorite's tree), so a row is its folder plus the top-level row it hangs from.
struct SidebarRowID: Hashable {
    enum Section { case favorites, places }

    let section: Section
    /// Path of the top-level row this row belongs to.
    let root: String
    let path: String

    /// The row to highlight when the folder changed outside the sidebar: the current row if it
    /// is that folder, else the folder's own favorite, else its row in the current tree, else in
    /// the first favorite or (most specific) place that contains it.
    static func row(for path: String, current: SidebarRowID?, favorites: [String], places: [String]) -> SidebarRowID? {
        if let current, current.path == path { return current }
        if favorites.contains(path) { return SidebarRowID(section: .favorites, root: path, path: path) }
        func contains(_ root: String) -> Bool {
            path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
        if let current, contains(current.root) {
            return SidebarRowID(section: current.section, root: current.root, path: path)
        }
        if let root = favorites.first(where: contains) {
            return SidebarRowID(section: .favorites, root: root, path: path)
        }
        if let root = places.filter(contains).max(by: { $0.count < $1.count }) {
            return SidebarRowID(section: .places, root: root, path: path)
        }
        return nil
    }
}

private struct FolderRow: View {
    let url: URL
    let section: SidebarRowID.Section
    let root: String
    let browser: Browser
    @State private var hovering = false

    var body: some View {
        DisclosureGroup(isExpanded: expanded) {
            ForEach(browser.subfolders[url.path] ?? [], id: \.path) { child in
                FolderRow(url: child, section: section, root: root, browser: browser)
            }
        } label: {
            HStack {
                Label(Locations.name(for: url), systemImage: Locations.symbol(for: url))
                Spacer(minLength: 4)
                // Star appears on hover: outline adds the folder to Favorites, filled removes it.
                if showsStar {
                    Button(favoriteTitle, systemImage: isFavorite ? "star.fill" : "star", action: toggleFavorite)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(isFavorite ? .yellow : .secondary)
                        .help(favoriteTitle)
                }
            }
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .contextMenu {
                Button(favoriteTitle, action: toggleFavorite)
            }
        }
        .tag(SidebarRowID(section: section, root: root, path: url.path))
    }

    private var showsStar: Bool {
        #if DEMO
        if browser.demoHoverRow == SidebarRowID(section: section, root: root, path: url.path) { return true }
        #endif
        return hovering
    }

    private var isFavorite: Bool {
        browser.favorites.contains(url)
    }

    private var favoriteTitle: String {
        isFavorite ? "Quitar de Favoritos" : "Añadir a Favoritos"
    }

    private func toggleFavorite() {
        if isFavorite {
            browser.removeFavorite(url)
        } else {
            browser.favorites.add(url)
        }
    }

    private var expanded: Binding<Bool> {
        Binding(get: { browser.isExpanded(url) }, set: { browser.setExpanded(url, $0) })
    }
}
