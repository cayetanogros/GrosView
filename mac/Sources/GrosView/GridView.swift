import ImageIO
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Files and folders of the current folder, as thumbnails, details or a list.
/// Every change to files on disk starts here.
struct GridView: View {
    let browser: Browser
    /// Taking focus from the sidebar is what routes the keyboard to the grid (see `KeyboardControl`).
    @FocusState private var focused: Bool

    @AppStorage(ViewOption.mode) private var mode = ViewMode.thumbnails
    @AppStorage(ViewOption.thumbnailSize) private var thumbnailSize = ViewOption.defaultSize
    @AppStorage(ViewOption.lockGrid) private var lockGrid = false
    @AppStorage(ViewOption.tiles) private var tiles = false
    @AppStorage(ViewOption.thumbnailOnly) private var thumbnailOnly = false
    @AppStorage(ViewOption.spacing) private var spacingSetting = ViewOption.defaultSpacing

    /// Gap between cells, set in the bottom bar: room to start a rubber band between items.
    private var spacing: CGFloat { CGFloat(spacingSetting) }
    private let padding: CGFloat = 16

    /// Rubber band selection.
    private static let selectionSpace = "selectionArea"
    @State private var marquee: CGRect?
    @State private var marqueeBase: Set<String> = []
    /// Where the drag being tracked started, and whether on an item. A file drag ends outside
    /// SwiftUI without `onEnded`, so a new start is what tells a new drag.
    @State private var dragStart: CGPoint?
    @State private var dragStartedOnItem = false

    var body: some View {
        GeometryReader { geometry in
            let layout = layout(width: geometry.size.width)
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if mode == .list {
                            list(compact: geometry.size.width < 700)
                        } else {
                            grid(layout)
                        }
                    }
                    // LazyVGrid keeps stale cells (old cell type, old sizes) when its structure
                    // changes in place, so it is rebuilt whenever the structure changes.
                    .id(structureKey(layout))
                    // Empty space below the items still takes clicks and rubber band drags.
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
                    .contentShape(.rect)
                    .coordinateSpace(.named(Self.selectionSpace))
                    .overlay(alignment: .topLeading) { marqueeRectangle }
                    .simultaneousGesture(marqueeGesture(layout))
                    // Right click on empty space; items have their own menu.
                    .contextMenu {
                        Button("Nueva carpeta…") { browser.promptNewFolder() }
                    }
                    #if DEMO
                    .onChange(of: browser.demoMarquee) { _, demo in showDemoMarquee(demo, layout) }
                    .background(GeometryReader { content in
                        let origin = content.frame(in: .global).origin
                        let _ = browser.demoFrame = { layout.frame(at: $0).offsetBy(dx: origin.x, dy: origin.y) }
                        Color.clear
                    })
                    #endif
                }
                // New folder, new scroll view: starts at the top.
                .id(browser.folder?.path)
                .onChange(of: browser.selectedItem?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                .onChange(of: structureKey(layout)) {
                    // The rebuilt grid reflows: keep the selection in view.
                    if let id = browser.selectedItem?.id { proxy.scrollTo(id) }
                }
            }
            .onChange(of: layout.columns, initial: true) { _, columns in
                browser.columns = columns
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .simultaneousGesture(TapGesture().onEnded { focused = true })
        .onAppear { focused = true }
        // Cloud files get downloaded while selected, to be ready for a drag to another app.
        .task(id: browser.selection) {
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { await DragCopies.prepare(browser.items.filter(browser.isSelected)) }
        }
        .overlay {
            if browser.items.isEmpty {
                ContentUnavailableView("Carpeta vacía", systemImage: "folder")
                    // Clicks go through to the empty space below, for its menu.
                    .allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ViewOptionsBar(browser: browser)
        }
    }

    private func grid(_ layout: Layout) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(layout.cellWidth), spacing: spacing, alignment: .top), count: layout.columns),
            alignment: .leading,
            spacing: spacing
        ) {
            ForEach(Array(browser.items.enumerated()), id: \.element.id) { index, item in
                let isSelected = browser.isSelected(item)
                if mode == .details {
                    interactive(index, item, DetailsCell(item: item, isSelected: isSelected, side: layout.side, width: layout.cellWidth, height: layout.rowHeight, tiles: tiles))
                } else {
                    interactive(index, item, ThumbnailCell(item: item, isSelected: isSelected, side: layout.side, width: layout.cellWidth, height: layout.rowHeight, tiles: tiles, showName: !thumbnailOnly))
                }
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(compact: Bool) -> some View {
        LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
            Section {
                ForEach(Array(browser.items.enumerated()), id: \.element.id) { index, item in
                    interactive(index, item, ListRow(item: item, isSelected: browser.isSelected(item), isOdd: index % 2 == 1, compact: compact))
                }
            } header: {
                ListRow.header(compact: compact)
            }
        }
    }

    /// Click to select (Cmd and Shift as in Finder), double-click to open, drag out or onto
    /// a folder (a selected item carries the whole selection), and the folder context menu.
    private func interactive(_ index: Int, _ item: FileItem, _ content: some View) -> some View {
        content
            .id(item.id)
            .contentShape(.rect)
            .modifier(FolderDropTarget(
                folder: item.isFolder ? item.target : nil, browser: browser,
                cornerRadius: mode == .list ? 4 : 10, draggedItem: item.url
            ))
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in
                FileDrag.begin(browser.targets(of: item)) { browser.dragEnded($0) }
            })
            .gesture(TapGesture(count: 2).onEnded { browser.openItem(at: index) })
            .simultaneousGesture(TapGesture().onEnded {
                let flags = NSEvent.modifierFlags
                browser.click(index, command: flags.contains(.command), shift: flags.contains(.shift))
            })
            .contextMenu {
                if item.isFolder {
                    Button("Añadir a Favoritos") { browser.favorites.add(item.target) }
                        .disabled(browser.favorites.contains(item.target))
                } else {
                    if Crop.canCrop(item.url) {
                        Button("Recortar") {
                            browser.select(index)
                            browser.startCrop()
                        }
                    }
                    OpenWithDefaultButton(url: item.url)
                    OpenWithMenu(url: item.url)
                }
                Divider()
                ItemEditMenu(browser: browser, item: item)
                Divider()
                Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            }
    }

    /// Drag on empty space draws a rubber band and selects what it touches. With Cmd or in
    /// multi-select mode it adds to the selection. A plain click on empty space clears it.
    private func marqueeGesture(_ layout: Layout) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.selectionSpace))
            .onChanged { drag in
                if dragStart != drag.startLocation {
                    dragStart = drag.startLocation
                    marquee = nil
                    // Drags that start on an item drag the file out; they are not a rubber band.
                    dragStartedOnItem = layout.index(at: drag.startLocation, count: browser.items.count) != nil
                    let additive = NSEvent.modifierFlags.contains(.command) || browser.multiSelectMode
                    marqueeBase = additive ? browser.selection : []
                }
                guard !dragStartedOnItem,
                      abs(drag.translation.width) > 3 || abs(drag.translation.height) > 3
                else { return }
                let rect = CGRect(
                    x: min(drag.startLocation.x, drag.location.x),
                    y: min(drag.startLocation.y, drag.location.y),
                    width: abs(drag.translation.width),
                    height: abs(drag.translation.height)
                )
                marquee = rect
                let touched = layout.indices(in: rect, count: browser.items.count).map { browser.items[$0].id }
                browser.setSelection(marqueeBase.union(touched))
            }
            .onEnded { _ in
                if !dragStartedOnItem, marquee == nil, !NSEvent.modifierFlags.contains(.command) {
                    browser.clearSelection()
                }
                dragStart = nil
                marquee = nil
            }
    }

    #if DEMO
    /// Demo recording only: draws the scripted rubber band and selects through the same layout
    /// hit test a real drag uses.
    private func showDemoMarquee(_ demo: DemoMarquee?, _ layout: Layout) {
        guard let demo else {
            marquee = nil
            return
        }
        let first = layout.frame(at: demo.from)
        let start = CGPoint(x: first.minX - 6, y: first.minY - 6)
        let rowEnd = layout.frame(at: min(demo.from + layout.columns - 1, browser.items.count - 1))
        let target = CGPoint(x: max(rowEnd.maxX, layout.frame(at: demo.to).maxX) + 6, y: layout.frame(at: demo.to).maxY + 6)
        let end = CGPoint(
            x: start.x + (target.x - start.x) * demo.progress,
            y: start.y + (target.y - start.y) * demo.progress
        )
        let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
        marquee = rect
        browser.setSelection(Set(layout.indices(in: rect, count: browser.items.count).map { browser.items[$0].id }))
    }
    #endif

    @ViewBuilder
    private var marqueeRectangle: some View {
        if let marquee {
            Rectangle()
                .fill(Color.accentColor.opacity(0.15))
                .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1))
                .frame(width: marquee.width, height: marquee.height)
                .offset(x: marquee.minX, y: marquee.minY)
                .allowsHitTesting(false)
        }
    }

    /// Where every item sits in the selection area. All cells in a view share one height, so
    /// positions are computed rather than measured, and hold for cells not drawn yet.
    private struct Layout {
        let columns: Int
        let cellWidth: CGFloat
        let side: CGFloat
        let rowHeight: CGFloat
        let origin: CGPoint
        let spacing: CGFloat

        func frame(at index: Int) -> CGRect {
            CGRect(
                x: origin.x + CGFloat(index % columns) * (cellWidth + spacing),
                y: origin.y + CGFloat(index / columns) * (rowHeight + spacing),
                width: cellWidth,
                height: rowHeight
            )
        }

        func index(at point: CGPoint, count: Int) -> Int? {
            (0..<count).first { frame(at: $0).contains(point) }
        }

        func indices(in rect: CGRect, count: Int) -> [Int] {
            (0..<count).filter { frame(at: $0).intersects(rect) }
        }
    }

    /// Everything that changes which cells the grid holds or how they stack.
    /// Thumbnail size and spacing are left out: they change continuously while their sliders move.
    private func structureKey(_ layout: Layout) -> String {
        "\(mode.rawValue)|\(layout.columns)|\(tiles)|\(thumbnailOnly)|\(lockGrid)"
    }

    /// Columns that fit the width. A locked grid stretches cells so the columns fill the row
    /// exactly: thumbnails grow in the thumbnails view, the text column in the details view.
    private func layout(width: CGFloat) -> Layout {
        if mode == .list {
            // Full-width rows, starting below the column header.
            return Layout(
                columns: 1, cellWidth: width, side: ListRow.iconSide, rowHeight: ListRow.height,
                origin: CGPoint(x: 0, y: ListRow.height), spacing: 0
            )
        }

        let available = max(width - padding * 2, 0)
        let chrome = mode == .details ? DetailsCell.chrome : ThumbnailCell.chrome
        let natural = CGFloat(thumbnailSize) + chrome
        let columns = max(1, Int((available + spacing) / (natural + spacing)))
        var cellWidth = natural
        var side = CGFloat(thumbnailSize)
        if lockGrid {
            cellWidth = (available - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            if mode == .thumbnails { side = max(cellWidth - chrome, 16) }
        }
        let rowHeight = mode == .details
            ? DetailsCell.height(side: side)
            : ThumbnailCell.height(side: side, tiles: tiles, showName: !thumbnailOnly)
        return Layout(
            columns: columns, cellWidth: cellWidth, side: side, rowHeight: rowHeight,
            origin: CGPoint(x: padding, y: padding), spacing: spacing
        )
    }
}

/// Rotate, rename and delete. On a selected item, rotate and delete act on the whole selection.
/// A separate view, so the selection is only read when the menu is shown.
private struct ItemEditMenu: View {
    let browser: Browser
    let item: FileItem

    var body: some View {
        let targets = browser.targets(of: item)
        if !item.isFolder, Crop.canCrop(item.url) {
            Button("Girar a la izquierda") { Task { await browser.rotate(targets, clockwise: false) } }
            Button("Girar a la derecha") { Task { await browser.rotate(targets, clockwise: true) } }
            Divider()
        }
        Button("Renombrar…") { browser.promptRename(item) }
        Button(targets.count > 1 ? "Mover \(targets.count) elementos a la papelera" : "Mover a la papelera", role: .destructive) {
            Task { await browser.delete(targets) }
        }
    }
}

/// "Abrir con Vista Previa": the file's default app, one click away.
/// A separate view, so the app lookup runs only when the menu is shown.
private struct OpenWithDefaultButton: View {
    let url: URL

    var body: some View {
        if let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
            Button("Abrir con \(OpenWithMenu.name(of: app))") {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}

/// Finder's "Open With" submenu: the default app first, then every other app that can open the file.
/// A separate view, so the app lookup runs only when the menu is shown.
private struct OpenWithMenu: View {
    let url: URL

    var body: some View {
        let workspace = NSWorkspace.shared
        let defaultApp = workspace.urlForApplication(toOpen: url)
        Menu("Abrir con") {
            if let defaultApp {
                appButton(defaultApp, title: String(localized: "\(Self.name(of: defaultApp)) (predeterminada)"))
                Divider()
            }
            ForEach(workspace.urlsForApplications(toOpen: url).filter { $0 != defaultApp }, id: \.self) { app in
                appButton(app, title: Self.name(of: app))
            }
        }
    }

    private func appButton(_ app: URL, title: String) -> some View {
        Button {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(nsImage: Self.icon(of: app))
            }
        }
    }

    /// "Vista Previa", without ".app" even when Finder shows extensions.
    static func name(of app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static func icon(of app: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}

// MARK: - Cells

private struct ThumbnailCell: View {
    /// Width around the thumbnail: image padding plus margin.
    static let chrome: CGFloat = 16
    /// Room for two lines of name.
    private static let nameHeight: CGFloat = 30

    static func height(side: CGFloat, tiles: Bool, showName: Bool) -> CGFloat {
        side + 8 + (showName ? 4 + nameHeight : 0) + (tiles ? 12 : 0)
    }

    let item: FileItem
    let isSelected: Bool
    let side: CGFloat
    let width: CGFloat
    let height: CGFloat
    let tiles: Bool
    let showName: Bool

    var body: some View {
        VStack(spacing: 4) {
            ThumbnailImage(item: item, side: side)
                .padding(4)
                .background(!tiles && isSelected ? Color.secondary.opacity(0.25) : .clear, in: .rect(cornerRadius: 8))
            if showName {
                Text(item.name)
                    .font(.caption)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(!tiles && isSelected ? .white : .primary)
                    .padding(.horizontal, 4)
                    .background(!tiles && isSelected ? Color.accentColor : .clear, in: .rect(cornerRadius: 4))
                    .frame(height: Self.nameHeight, alignment: .top)
            }
        }
        .padding(.vertical, tiles ? 6 : 0)
        .frame(width: width, height: height, alignment: .top)
        .background {
            if tiles { Tile(isSelected: isSelected) }
        }
    }
}

private struct DetailsCell: View {
    /// Width besides the thumbnail: padding, spacing and the text column.
    static let chrome: CGFloat = 16 + 10 + 200

    /// Thumbnail or text block (two-line name plus four detail lines), whichever is taller, plus padding.
    static func height(side: CGFloat) -> CGFloat {
        max(side, 96) + 16
    }

    let item: FileItem
    let isSelected: Bool
    let side: CGFloat
    let width: CGFloat
    let height: CGFloat
    let tiles: Bool

    var body: some View {
        let info = FileInfo(item)
        HStack(alignment: .top, spacing: 10) {
            ThumbnailImage(item: item, side: side)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                Group {
                    Text(info.kind)
                    Text(info.modified)
                    if !item.isFolder { Text(info.size) }
                    if item.isImage { Dimensions(item: item) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: width, height: height, alignment: .topLeading)
        .background {
            if tiles {
                Tile(isSelected: isSelected)
            } else if isSelected {
                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.2))
            }
        }
    }
}

private struct ListRow: View {
    static let iconSide: CGFloat = 18
    static let height: CGFloat = 24
    private static let dateWidth: CGFloat = 150
    private static let sizeWidth: CGFloat = 70
    private static let dimensionsWidth: CGFloat = 90
    private static let kindWidth: CGFloat = 140

    let item: FileItem
    let isSelected: Bool
    let isOdd: Bool
    /// Narrow window: only name, date and size.
    let compact: Bool

    var body: some View {
        let info = FileInfo(item)
        HStack(spacing: 8) {
            ThumbnailImage(item: item, side: Self.iconSide)
            Text(item.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(info.modified).frame(width: Self.dateWidth, alignment: .leading)
            Text(info.size).frame(width: Self.sizeWidth, alignment: .trailing)
            if !compact {
                Group {
                    if item.isImage { Dimensions(item: item) }
                }
                .frame(width: Self.dimensionsWidth, alignment: .trailing)
                Text(info.kind).frame(width: Self.kindWidth, alignment: .leading)
            }
        }
        .lineLimit(1)
        .font(.callout)
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.horizontal, 16)
        .frame(height: ListRow.height)
        .background(isSelected ? Color.accentColor : isOdd ? Color.secondary.opacity(0.06) : .clear)
    }

    static func header(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: iconSide)
            Text("Nombre").frame(maxWidth: .infinity, alignment: .leading)
            Text("Fecha de modificación").frame(width: dateWidth, alignment: .leading)
            Text("Tamaño").frame(width: sizeWidth, alignment: .trailing)
            if !compact {
                Text("Dimensiones").frame(width: dimensionsWidth, alignment: .trailing)
                Text("Tipo").frame(width: kindWidth, alignment: .leading)
            }
        }
        .lineLimit(1)
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: ListRow.height)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Card behind an item when "Azulejos" is on.
private struct Tile: View {
    let isSelected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        shape
            .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08))
            .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2 : 1))
    }
}

// MARK: - File details

/// Date, size and kind, read from resource values the folder listing already prefetched.
struct FileInfo {
    nonisolated static let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .localizedTypeDescriptionKey]

    let modified: String
    let size: String
    let kind: String

    init(_ item: FileItem) {
        let values = try? item.url.resourceValues(forKeys: Self.keys)
        modified = values?.contentModificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "--"
        size = item.isFolder
            ? "--"
            : values?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "--"
        kind = values?.localizedTypeDescription ?? ""
    }
}

/// Pixel size of an image, read from its header off the main thread.
private struct Dimensions: View {
    let item: FileItem
    @State private var text: String?

    var body: some View {
        Text(text ?? " ")
            .task(id: item.id) { text = await pixelSize(of: item.url) }
    }
}

@concurrent
private func pixelSize(of url: URL) async -> String? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    // EXIF orientations 5-8 are rotated a quarter turn.
    let rotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
    return rotated ? "\(height) × \(width)" : "\(width) × \(height)"
}

// MARK: - Thumbnails

private struct ThumbnailImage: View {
    let item: FileItem
    let side: CGFloat
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    init(item: FileItem, side: CGFloat) {
        self.item = item
        self.side = side
        _image = State(initialValue: Thumbnails.cached(item, side: side) ?? Thumbnails.largestCached(item))
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: side, height: side)
        .task(id: Thumbnails.key(item, Thumbnails.bucket(for: side))) {
            if item.isFolder {
                // The generic folder icon: asking for this folder's own icon reads it on the main
                // thread, and a folder whose File Provider or privacy check hangs froze the app.
                image = NSWorkspace.shared.icon(for: .folder)
            } else if let loaded = await Thumbnails.load(item, side: side, scale: scale) {
                image = loaded
            }
        }
    }
}

/// Quick Look thumbnails (or the file type icon when there is none), cached per file version and size.
enum Thumbnails {
    private static let cache = NSCache<NSString, NSImage>()
    /// Thumbnails are made in a few fixed sizes, so resizing the grid reuses them.
    private static let buckets: [CGFloat] = [64, 128, 256, 512]

    static func bucket(for side: CGFloat) -> CGFloat {
        buckets.first { side <= $0 } ?? 512
    }

    static func cached(_ item: FileItem, side: CGFloat) -> NSImage? {
        cache.object(forKey: key(item, bucket(for: side)) as NSString)
    }

    /// Largest thumbnail already made, e.g. for the viewer while it decodes the full image.
    static func largestCached(_ item: FileItem) -> NSImage? {
        buckets.reversed().lazy.compactMap { cache.object(forKey: key(item, $0) as NSString) }.first
    }

    static func load(_ item: FileItem, side: CGFloat, scale: CGFloat) async -> NSImage? {
        let bucket = bucket(for: side)
        let key = key(item, bucket) as NSString
        if let image = cache.object(forKey: key) { return image }
        let request = QLThumbnailGenerator.Request(
            fileAt: item.url,
            size: CGSize(width: bucket, height: bucket),
            scale: scale,
            representationTypes: .all
        )
        guard let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        else { return nil }
        let image = thumbnail.nsImage
        cache.setObject(image, forKey: key)
        return image
    }

    /// Path, modification date and size: an edited file never gets its old thumbnail back.
    static func key(_ item: FileItem, _ bucket: CGFloat) -> String {
        "\(item.url.path)#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)#\(Int(bucket))"
    }
}
