import SwiftUI
import UniformTypeIdentifiers

/// Folder tree. Favorites can be added, removed and reordered here; that edits the
/// shortcut list only. Files dropped on a folder row move into it (see `FolderDropTarget`).
/// The tree is drawn as flat rows (see `SidebarRow`) so each row can draw its guide lines
/// and the path down to the selected folder.
struct SidebarView: View {
    let browser: Browser
    @State private var places: [URL] = []
    /// The one highlighted row; the same folder can be on screen in several rows.
    @State private var selectedRow: SidebarRowID?

    var body: some View {
        let favorites = tree(browser.visibleFavorites, .favorites)
        let placeRows = tree(places, .places)
        ScrollViewReader { proxy in
            List(selection: selection) {
                Section("Favoritos") {
                    ForEach(favorites) { row in
                        FolderRow(row: row, browser: browser)
                            .moveDisabled(row.depth > 0)
                    }
                    // Offsets count rows; favorites are the top-level ones.
                    .onMove { source, destination in
                        browser.favorites.move(
                            fromOffsets: IndexSet(source.map { browser.favoriteIndex(visible: SidebarRow.rootIndex(at: $0, in: favorites)) }),
                            toOffset: browser.favoriteIndex(visible: SidebarRow.rootIndex(at: destination, in: favorites))
                        )
                    }
                    .dropDestination(for: URL.self) { urls, offset in
                        let index = browser.favoriteIndex(visible: SidebarRow.rootIndex(at: offset, in: favorites))
                        // Reversed so several folders keep their order at the drop point.
                        for url in urls.reversed() { browser.favorites.add(url, at: index) }
                    }
                }
                Section("Ubicaciones") {
                    ForEach(placeRows) { row in
                        FolderRow(row: row, browser: browser)
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: selectedRow) { _, row in
                if let row { proxy.scrollTo(row) }
            }
        }
        // The folder changed from the grid, Cmd+Up or undo: highlight one fitting row, and
        // expand the tree down to it so it is on screen.
        .onChange(of: browser.folder?.path, initial: true) { _, path in
            selectedRow = path.flatMap {
                SidebarRowID.row(
                    for: $0,
                    current: selectedRow,
                    favorites: browser.visibleFavorites.map(\.path),
                    places: places.map(\.path)
                )
            }
            if let selectedRow { browser.reveal(selectedRow.path, under: selectedRow.root) }
        }
        .task { places = await Locations.places() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            browser.refreshAll()
            Task { places = await Locations.places() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            browser.refreshAll()
            Task { places = await Locations.places() }
        }
    }

    private func tree(_ roots: [URL], _ section: SidebarRowID.Section) -> [SidebarRow] {
        SidebarRow.tree(
            roots, section: section, expanded: browser.expanded, subfolders: browser.subfolders, selected: selectedRow
        )
    }

    private var selection: Binding<SidebarRowID?> {
        Binding(
            get: { selectedRow },
            set: { row in
                selectedRow = row
                if let row, row.path != browser.folder?.path { browser.go(to: URL(filePath: row.path)) }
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

/// One visible row of the folder tree: a favorite or place, or a subfolder of an expanded row,
/// with what it needs to draw its guide lines.
struct SidebarRow: Identifiable {
    /// Width of one tree level: the disclosure chevron's column.
    static let indent: CGFloat = 14

    /// How a guide line column relates to the selected row.
    enum Trail: Equatable {
        case none
        /// The whole vertical line leads on down to the selected row.
        case through
        /// Only the top half and the tick: this row is on the way to the selected row.
        case arrival
    }

    let id: SidebarRowID
    /// Paths of the folders above it, from the top-level row down to the parent.
    let ancestors: [String]
    /// Whether the parent has more subfolders below this one: its connector goes on down.
    let hasNextSibling: Bool
    /// For each level between the top-level row and the parent: whether that level's line
    /// runs on past this row to later subfolders.
    let continues: [Bool]
    /// Per guide column (one per level above): whether it is part of the path to the selected row.
    var trail: [Trail]
    /// A folder that contains the selected row.
    var isOnPath = false

    var depth: Int { ancestors.count }
    var url: URL { URL(filePath: id.path, directoryHint: .isDirectory) }

    /// The rows of `roots` and, depth first, of every expanded folder below them, with the
    /// path to `selected` marked.
    static func tree(
        _ roots: [URL], section: SidebarRowID.Section,
        expanded: Set<String>, subfolders: [String: [URL]], selected: SidebarRowID?
    ) -> [SidebarRow] {
        var rows: [SidebarRow] = []
        func visit(_ url: URL, root: String, ancestors: [String], continues: [Bool], hasNextSibling: Bool) {
            rows.append(SidebarRow(
                id: SidebarRowID(section: section, root: root, path: url.path),
                ancestors: ancestors, hasNextSibling: hasNextSibling, continues: continues, trail: []
            ))
            guard expanded.contains(url.path) else { return }
            let children = subfolders[url.path] ?? []
            for (index, child) in children.enumerated() {
                visit(
                    child, root: root, ancestors: ancestors + [url.path],
                    // Top-level rows draw no line of their own.
                    continues: ancestors.isEmpty ? [] : continues + [hasNextSibling],
                    hasNextSibling: index < children.count - 1
                )
            }
        }
        for root in roots {
            visit(root, root: root.path, ancestors: [], continues: [], hasNextSibling: false)
        }
        markTrail(&rows, to: selected)
        return rows
    }

    /// Marks the folders above the selected row and the guide line segments leading to it.
    private static func markTrail(_ rows: inout [SidebarRow], to selected: SidebarRowID?) {
        for index in rows.indices { rows[index].trail = Array(repeating: .none, count: rows[index].depth) }
        guard let target = rows.firstIndex(where: { $0.id == selected }) else { return }
        let goal = rows[target]
        for index in rows.indices[...target] {
            let row = rows[index]
            guard row.id.section == goal.id.section, row.id.root == goal.id.root else { continue }
            rows[index].isOnPath = goal.ancestors.contains(row.id.path)
            for level in 0..<row.depth where level < goal.depth && goal.ancestors[level] == row.ancestors[level] {
                // Under the same folder at this level: compare the subfolders each one goes through.
                let mine = level + 1 < row.depth ? row.ancestors[level + 1] : row.id.path
                let goals = level + 1 < goal.depth ? goal.ancestors[level + 1] : goal.id.path
                if mine == goals {
                    if level == row.depth - 1 { rows[index].trail[level] = .arrival }
                } else {
                    // Rows come depth first, so this branch sits above the selected one.
                    rows[index].trail[level] = .through
                }
            }
        }
    }

    /// The favorite index for a list offset: how many top-level rows come before it.
    static func rootIndex(at offset: Int, in rows: [SidebarRow]) -> Int {
        rows.prefix(offset).count(where: { $0.depth == 0 })
    }
}

private struct FolderRow: View {
    let row: SidebarRow
    let browser: Browser
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            disclosure
            Label(Locations.name(for: row.url), systemImage: Locations.symbol(for: row.url))
                .symbolVariant(row.isOnPath ? .fill : .none)
                .fontWeight(row.isOnPath ? .semibold : nil)
                .lineLimit(1)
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
        .padding(.leading, CGFloat(row.depth) * SidebarRow.indent)
        .frame(maxHeight: .infinity)
        .background(alignment: .leading) { TreeGuides(row: row) }
        // No gap between rows, so guide lines and tints run on unbroken from row to row.
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(favoriteTitle, action: toggleFavorite)
        }
        // A drag resting on a closed folder opens it, so files can go deeper, as in Finder.
        .modifier(FolderDropTarget(folder: row.url, browser: browser, cornerRadius: 5) {
            if !isExpanded { setExpanded(true) }
        })
        .tag(row.id)
    }

    /// Chevron that expands and collapses the row. It takes clicks in the full height of the row
    /// and up to the folder icon: a near miss would open the folder instead. Hidden once the
    /// folder is known to have no subfolders, but still there, so a second click does not open it.
    private var disclosure: some View {
        let isEmpty = isExpanded && browser.subfolders[row.id.path]?.isEmpty ?? false
        return Button {
            if !isEmpty { setExpanded(!isExpanded) }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .opacity(isEmpty ? 0 : 1)
                .frame(width: SidebarRow.indent)
                .frame(maxHeight: .infinity)
                .padding(.leading, Self.chevronMargin.leading)
                .padding(.trailing, Self.chevronMargin.trailing)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Contraer" : "Expandir")
        .accessibilityHidden(isEmpty)
        // The margins only take clicks; the layout stays that of the chevron's column.
        .padding(.leading, -Self.chevronMargin.leading)
        .padding(.trailing, -Self.chevronMargin.trailing)
        // Above the label, which its margin overlaps.
        .zIndex(1)
    }

    private static let chevronMargin = (leading: CGFloat(8), trailing: CGFloat(6))

    private var isExpanded: Bool {
        browser.isExpanded(row.url)
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(.smooth(duration: 0.25)) { browser.setExpanded(row.url, value) }
    }

    private var showsStar: Bool {
        #if DEMO
        if browser.demoHoverRow == row.id { return true }
        #endif
        return hovering
    }

    private var isFavorite: Bool {
        browser.favorites.contains(row.url)
    }

    private var favoriteTitle: String {
        isFavorite ? String(localized: "Quitar de Favoritos") : String(localized: "Añadir a Favoritos")
    }

    private func toggleFavorite() {
        if isFavorite {
            browser.removeFavorite(row.url)
        } else {
            browser.favorites.add(row.url)
        }
    }
}

/// The tree's guide lines in a row's indentation, one column per level above it, with a tinted
/// band from the parent's line on that gets stronger with depth. The lines on the path to the
/// selected folder take the accent color.
private struct TreeGuides: View {
    let row: SidebarRow

    var body: some View {
        let indent = SidebarRow.indent
        Canvas { context, size in
            guard row.depth > 0 else { return }
            let mid = size.height / 2
            let plain = GraphicsContext.Shading.color(.secondary.opacity(0.45))
            let accent = GraphicsContext.Shading.color(.accentColor)
            // The band starts at the parent's line, so each level reads as a block inside it.
            let bandStart = (CGFloat(row.depth) - 0.5) * indent
            context.fill(
                Path(CGRect(x: bandStart, y: 0, width: size.width - bandStart, height: size.height)),
                with: .color(.primary.opacity(0.035 * Double(min(row.depth, 4))))
            )
            for level in 0..<row.depth {
                // Centered under the chevron of the folder at this level.
                let x = (CGFloat(level) + 0.5) * indent
                func line(_ from: CGPoint, _ to: CGPoint, _ shading: GraphicsContext.Shading) {
                    context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: shading, lineWidth: 1)
                }
                let trail = row.trail[level]
                if level == row.depth - 1 {
                    // This row's own connector: ├ or └, then a tick to its chevron.
                    let arrives = trail == .arrival
                    line(CGPoint(x: x, y: 0), CGPoint(x: x, y: mid), arrives || trail == .through ? accent : plain)
                    if row.hasNextSibling {
                        line(CGPoint(x: x, y: mid), CGPoint(x: x, y: size.height), trail == .through ? accent : plain)
                    }
                    line(CGPoint(x: x, y: mid), CGPoint(x: x + indent / 2, y: mid), arrives ? accent : plain)
                } else if row.continues[level] {
                    line(CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height), trail == .through ? accent : plain)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Makes a folder (grid cell or sidebar row) take files dropped on it: they move in, or with
/// Cmd held they are copied. Highlighted while a drag is over it.
struct FolderDropTarget: ViewModifier {
    /// Nil: not a folder, takes no drops.
    let folder: URL?
    let browser: Browser
    var cornerRadius: CGFloat = 8
    /// The grid item this is, if any: one being dragged takes no drops, so letting go where the
    /// drag started does not move the rest of the selection into it.
    var draggedItem: URL?
    /// Runs when a drag rests on the folder for a moment.
    var onLinger: (() -> Void)?
    @State private var isTargeted = false

    private func isDemoTarget(_ folder: URL) -> Bool {
        #if DEMO
        browser.demoDropTarget?.path == folder.path
        #else
        false
        #endif
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if let folder {
            content
                // A delegate, not `dropDestination`: only it can say "move", which drops the + from the pointer.
                .onDrop(of: [.fileURL], delegate: FolderDropDelegate(folder: folder, browser: browser, draggedItem: draggedItem, isTargeted: $isTargeted))
                .overlay {
                    if isTargeted || isDemoTarget(folder) {
                        let shape = RoundedRectangle(cornerRadius: cornerRadius)
                        shape.fill(Color.accentColor.opacity(0.18))
                            .overlay(shape.strokeBorder(Color.accentColor, lineWidth: 2))
                            .allowsHitTesting(false)
                    }
                }
                .task(id: isTargeted) {
                    guard isTargeted, let onLinger else { return }
                    try? await Task.sleep(for: .seconds(0.8))
                    if !Task.isCancelled { onLinger() }
                }
        } else {
            content
        }
    }
}

private struct FolderDropDelegate: DropDelegate {
    let folder: URL
    let browser: Browser
    let draggedItem: URL?
    @Binding var isTargeted: Bool

    /// Cmd or Option (as in Finder) held: copy. Otherwise move.
    private static var copying: Bool {
        !NSEvent.modifierFlags.isDisjoint(with: [.command, .option])
    }

    func validateDrop(info: DropInfo) -> Bool {
        if let draggedItem, FileDrag.urls.contains(draggedItem) { return false }
        return info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: Self.copying ? .copy : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let copying = Self.copying
        // A drag from the grid: its files are known, whatever the drop hands over.
        let dragged = FileDrag.urls
        if !dragged.isEmpty {
            FileDrag.droppedInside = true
            Task { await browser.transfer(browser.plannedMoves(dragged, into: folder), copying: copying) }
            return true
        }
        let providers = info.itemProviders(for: [.fileURL])
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.fileURL(from: provider) { urls.append(url) }
            }
            await browser.transfer(browser.plannedMoves(urls, into: folder), copying: copying)
        }
        return true
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        let item = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier)
        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        return item as? URL
    }
}
