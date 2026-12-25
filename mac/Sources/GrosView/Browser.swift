import AppKit
import Observation
import os
import UniformTypeIdentifiers

/// Error domain and code only: file names stay out of the system log.
nonisolated private let logger = Logger(subsystem: "com.grosview.GrosView", category: "browser")

/// One item moved or copied by a drop, and where it went. Undo moves it back, or trashes the copy.
struct FileMove: Equatable {
    let from: URL
    let to: URL
}

/// How a move or copy is going, for the panel shown over the window. Drops made while another
/// one runs join it, so the count covers everything still to do.
struct TransferProgress: Equatable {
    enum Kind { case move, copy, putBack }

    let id = UUID()
    var kind: Kind
    /// Name of the folder the items go to.
    var place: String
    var total: Int
    /// Items dealt with, whether they went or not.
    var processed = 0
    var succeeded = 0

    var isFinished: Bool { processed == total }
    var fraction: Double { Double(processed) / Double(total) }
}

nonisolated struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let isFolder: Bool
    /// Symbolic link (e.g. ~/Dropbox -> ~/Library/CloudStorage/Dropbox). `isFolder` describes the target.
    var isLink = false
    /// Last content change. Part of the item's value, so an edit made in another app
    /// changes the item and its thumbnail is made again.
    var modified: Date?

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var isImage: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true }
    /// Video or audio, played in the viewer.
    var isPlayable: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) == true }
    var type: UTType { UTType(filenameExtension: url.pathExtension) ?? .data }
    /// Where the item really lives: the link target for links, the item itself otherwise.
    var target: URL { isLink ? url.resolvingSymlinksInPath() : url }
}

/// State of the browser window: current folder, its items, selection, viewer, favorites and undo history.
@Observable
final class Browser {
    enum Direction { case left, right, up, down }

    private struct TrashedFile {
        let original: URL
        let trashed: URL
        /// Position in the folder before the deletion.
        let index: Int
        let isFolder: Bool
    }

    /// An image overwritten in place; `backup` holds the original.
    private struct EditedImage {
        let url: URL
        let backup: URL
    }

    /// Undoable changes, newest last. Cmd+Z reverts them in reverse order.
    private enum Change {
        /// One backspace: every file it trashed comes back with one undo.
        case trashed([TrashedFile])
        /// One drop or rename: every item it moved goes back with one undo.
        case moved([FileMove])
        /// One Cmd drop: every copy it made goes to the Trash with one undo.
        case copied([FileMove])
        case unfavorited(URL, index: Int)
        /// One crop or rotation: every image it overwrote gets its original back with one undo.
        case edited([EditedImage])
        case createdFolder(URL)
    }

    let favorites: Favorites
    private(set) var folder: URL?
    private(set) var items: [FileItem] = []
    /// Selected items, by id.
    private(set) var selection: Set<String> = []
    /// The focused item: arrows move from it, the viewer shows it, Return opens it.
    /// Always one of the selected items, or nil when nothing is selected.
    private(set) var selectedIndex: Int?
    /// Where Shift ranges start.
    private var anchorIndex: Int?
    /// Header toggle: plain clicks add and remove items, as if Cmd were held.
    var multiSelectMode = false
    private(set) var isViewing = false
    /// Crop mode in the viewer, editing `cropRect` (see `Crop`).
    private(set) var isCropping = false
    var cropRect = Crop.full
    /// Columns the grid currently shows; up/down move by this many items.
    var columns = 1
    var errorMessage: String?
    /// Move or copy under way, or just finished. Nil when there is nothing to show.
    private(set) var transferProgress: TransferProgress?
    /// Name typed for a new folder; set while the name prompt is shown.
    var newFolderName: String?
    /// Item being renamed and the name typed for it; set while the name prompt is shown.
    private(set) var renaming: FileItem?
    var newName = ""

    private(set) var expanded: Set<String> = []
    private(set) var subfolders: [String: [URL]] = [:]
    private var history: [Change] = []
    #if DEMO
    /// Demo recording only: the sidebar row drawn as hovered, and the scripted rubber band.
    var demoHoverRow: SidebarRowID?
    var demoMarquee: DemoMarquee?
    /// The folder drawn as if a drag were over it, and where the grid's cells are in the window.
    var demoDropTarget: URL?
    @ObservationIgnored var demoFrame: ((Int) -> CGRect)?
    #endif
    /// Trash moves and drops run one after another in the background; each new one waits for this.
    private var fileQueue: Task<Void, Never>?
    /// Folder listing started from the UI; a newer one cancels it. Kept so tests can wait for it.
    private var navigation: Task<Void, Never>?
    /// Sidebar subfolder listings still running, by folder; a newer one replaces the older.
    private var expansions: [String: Task<Void, Never>] = [:]
    private var pendingFileJobs = 0
    /// Goes up with every change made here to the files or the list. A background listing that
    /// started before one is out of date and is read again.
    private var revision = 0
    /// Favorites whose folder is not on disk now. They stay saved and come back with the folder
    /// (an external disk, a deletion undone).
    private var missingFavorites: Set<String> = []
    /// Folders changed on disk and not read again yet.
    private var changedFolders: Set<String> = []
    private var diskRefresh: Task<Void, Never>?
    @ObservationIgnored private lazy var watcher = FolderWatcher { [weak self] changed in
        Task { @MainActor in self?.diskChanged(changed) }
    }

    init(favorites: Favorites = Favorites()) {
        self.favorites = favorites
    }

    var selectedItem: FileItem? {
        guard let selectedIndex, items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    var canUndo: Bool { !history.isEmpty || pendingFileJobs > 0 }

    // MARK: Navigation

    func open(_ url: URL) {
        do {
            let contents = try Self.contents(of: url)
            show(url, contents)
        } catch {
            fail(error)
        }
    }

    /// Like `open`, but lists the folder off the main thread. Used at launch: a listing can
    /// block for a long time (links into cloud folders, privacy prompts, sleeping disks),
    /// and the window has to appear first.
    func openInBackground(_ url: URL) async {
        do {
            let contents = try await Self.readContents(of: url)
            show(url, contents)
        } catch {
            fail(error)
        }
    }

    /// Opens a folder from the UI. The listing runs off the main thread, so a slow folder
    /// (cloud files, network disks) never freezes the window; a newer request replaces it.
    /// `selecting` is a path in or under the folder: the item that holds it is selected once listed.
    func go(to url: URL, selecting path: String? = nil) {
        navigation?.cancel()
        navigation = Task {
            let contents: [FileItem]
            do {
                contents = try await Self.readContents(of: url)
            } catch {
                if !Task.isCancelled { fail(error) }
                return
            }
            guard !Task.isCancelled else { return }
            show(url, contents)
            if let path, let index = items.firstIndex(where: { path == $0.id || path.hasPrefix($0.id + "/") }) {
                select(index)
            }
        }
    }

    /// Waits for the folder and sidebar listings started from the UI (tests).
    func finishLoading() async {
        await navigation?.value
        while !expansions.isEmpty {
            let running = expansions
            for (path, task) in running {
                await task.value
                if expansions[path] == task { expansions[path] = nil }
            }
        }
    }

    /// Like `refresh`, but lists the folder off the main thread (changes made in other apps).
    /// If the folder is gone, shows the closest one above it that is still there.
    func refreshInBackground() async {
        while let folder {
            // Files on their way to the Trash already left the list: wait, or they would show again.
            await fileQueue?.value
            let started = revision
            let fresh = try? await Self.readContents(of: folder)
            let ancestor = fresh == nil ? await Self.closestAncestor(ofMissing: folder) : nil
            guard folder == self.folder else { return }
            guard started == revision else { continue }
            if let fresh {
                apply(fresh)
            } else if let ancestor {
                go(to: ancestor)
            }
            return
        }
    }

    /// Nil when the folder is still on disk (it could not be read for another reason).
    @concurrent
    private static func closestAncestor(ofMissing folder: URL) async -> URL? {
        guard isMissing(folder.path) else { return nil }
        var ancestor = folder.deletingLastPathComponent()
        while ancestor.path != "/", isMissing(ancestor.path) { ancestor.deleteLastPathComponent() }
        return ancestor
    }

    /// Only when the disk says it does not exist: no permission or no answer is not missing.
    private nonisolated static func isMissing(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    // MARK: Changes on disk

    /// Folders whose changes show on screen: the current one, the expanded ones and the favorites.
    /// The folders above the current one and the favorites count too, since deleting or renaming
    /// a folder is a change in its parent.
    var watchedFolders: Set<String> {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = expanded
        for url in favorites.urls + (folder.map { [$0] } ?? []) {
            var url = url
            paths.insert(url.path)
            while url.path != home, url.pathComponents.count > 2 {
                url.deleteLastPathComponent()
                paths.insert(url.path)
            }
        }
        return paths
    }

    func watch(_ folders: Set<String>) {
        watcher.watch(folders)
    }

    /// Reads everything on screen again: back from another app, or a disk came or went.
    /// Covers what the watcher cannot see, such as changes made on a network disk by others.
    func refreshAll() {
        diskChanged(watchedFolders)
    }

    /// One pass at a time; changes that arrive meanwhile go together in the next.
    private func diskChanged(_ paths: Set<String>) {
        changedFolders.formUnion(paths)
        guard diskRefresh == nil else { return }
        diskRefresh = Task {
            while !changedFolders.isEmpty {
                let changed = changedFolders
                changedFolders = []
                await updateMissingFavorites()
                let reloads = expanded.intersection(changed).map { loadSubfolders(of: URL(filePath: $0)) }
                for reload in reloads { await reload.value }
                if let folder, changed.contains(where: { folder.path == $0 || folder.path.hasPrefix($0 == "/" ? $0 : $0 + "/") }) {
                    await refreshInBackground()
                }
            }
            diskRefresh = nil
        }
    }

    /// The favorites whose folder exists, for the sidebar.
    var visibleFavorites: [URL] {
        favorites.urls.filter { !missingFavorites.contains($0.path) }
    }

    /// Turns a position among the visible favorites into one in the whole list.
    func favoriteIndex(visible index: Int) -> Int {
        let visible = visibleFavorites
        guard visible.indices.contains(index) else { return favorites.urls.count }
        return favorites.urls.firstIndex(of: visible[index]) ?? favorites.urls.count
    }

    private func updateMissingFavorites() async {
        let missing = await Self.missing(among: favorites.urls.map(\.path))
        if missing != missingFavorites { missingFavorites = missing }
    }

    @concurrent
    private static func missing(among paths: [String]) async -> Set<String> {
        Set(paths.filter(isMissing))
    }

    private func show(_ url: URL, _ contents: [FileItem]) {
        revision += 1
        items = contents
        folder = url
        isViewing = false
        isCropping = false
        if items.isEmpty { clearSelection() } else { select(0) }
    }

    /// Re-reads the current folder to pick up changes made in other apps (an image edited
    /// in Preview, files added or removed), keeping the selection on the items still there.
    func refresh() {
        guard let folder, let fresh = try? Self.contents(of: folder) else { return }
        revision += 1
        apply(fresh)
    }

    /// Swaps in a new listing of the current folder, keeping the selection on the items still there.
    private func apply(_ fresh: [FileItem]) {
        guard fresh != items else { return }
        let focusedID = selectedItem?.id
        items = fresh
        selection.formIntersection(fresh.map(\.id))
        selectedIndex = fresh.firstIndex { $0.id == focusedID } ?? fresh.indices.first { selection.contains(fresh[$0].id) }
        anchorIndex = selectedIndex
        if selectedItem == nil {
            isViewing = false
            isCropping = false
        }
    }

    /// Opens a subfolder of the current folder and reveals it in the sidebar.
    func enter(_ child: URL) {
        if let folder { setExpanded(folder, true) }
        go(to: child)
    }

    func goUp() {
        guard let folder, folder.path != "/" else { return }
        openAncestor(folder.deletingLastPathComponent())
    }

    /// Opens a folder above the current one (Cmd+Up, the breadcrumb) with the subfolder that
    /// leads back down selected.
    func openAncestor(_ ancestor: URL) {
        guard let previous = folder?.path else { return }
        go(to: ancestor, selecting: previous)
    }

    func openSelected() {
        if let selectedIndex { openItem(at: selectedIndex) }
    }

    /// Double-click or Return: folders open in the grid, images the app can crop open in its
    /// crop tool, other files in their default app.
    func openItem(at index: Int) {
        guard items.indices.contains(index) else { return }
        let item = items[index]
        if item.isFolder {
            enter(item.target)
        } else if Crop.canCrop(item.url) {
            select(index)
            startCrop()
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    /// In the grid, moves through every item; Shift extends the selection.
    /// In the viewer, steps between files only.
    func move(_ direction: Direction, extending: Bool = false) {
        guard !items.isEmpty else { return }
        guard let i = selectedIndex else {
            select(0)
            return
        }
        if isViewing {
            let forward = direction == .right || direction == .down
            if let next = fileIndex(from: forward ? i + 1 : i - 1, forward: forward) { select(next) }
            return
        }
        let target: Int? = switch direction {
        case .left: max(i - 1, 0)
        case .right: min(i + 1, items.count - 1)
        case .up: i - columns >= 0 ? i - columns : nil
        case .down:
            if i + columns < items.count {
                i + columns
            } else if i / columns < (items.count - 1) / columns {
                // Last row is shorter than this column: land on the last item, like Finder.
                items.count - 1
            } else {
                nil
            }
        }
        guard let target else { return }
        if extending { extendSelection(to: target) } else { select(target) }
    }

    // MARK: Selection

    func isSelected(_ item: FileItem) -> Bool {
        selection.contains(item.id)
    }

    /// Selects only this item.
    func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        selection = [items[index].id]
        selectedIndex = index
        anchorIndex = index
    }

    /// Mouse click: Shift selects a range, Cmd (or multi-select mode) adds or removes one item.
    func click(_ index: Int, command: Bool = false, shift: Bool = false) {
        guard items.indices.contains(index) else { return }
        if shift {
            extendSelection(to: index)
        } else if command || multiSelectMode {
            toggle(index)
        } else {
            select(index)
        }
    }

    func selectAll() {
        selection = Set(items.map(\.id))
        if selectedIndex == nil, !items.isEmpty {
            selectedIndex = 0
            anchorIndex = 0
        }
    }

    func clearSelection() {
        selection = []
        selectedIndex = nil
        anchorIndex = nil
    }

    /// Replaces the selection (rubber band, undo). Focus stays if still selected, else moves to the first one.
    func setSelection(_ ids: Set<String>) {
        selection = ids.intersection(items.map(\.id))
        if let selectedItem, ids.contains(selectedItem.id) { return }
        selectedIndex = items.indices.first { ids.contains(items[$0].id) }
        anchorIndex = selectedIndex
    }

    private func toggle(_ index: Int) {
        let id = items[index].id
        anchorIndex = index
        if selection.insert(id).inserted {
            selectedIndex = index
        } else {
            selection.remove(id)
            if selectedIndex == index {
                selectedIndex = items.indices.first { selection.contains(items[$0].id) }
            }
        }
    }

    /// Selects everything between the anchor and `index`.
    private func extendSelection(to index: Int) {
        let anchor = anchorIndex ?? selectedIndex ?? index
        selection = Set(items[min(anchor, index)...max(anchor, index)].map(\.id))
        selectedIndex = index
        anchorIndex = anchor
    }

    /// What a menu opened on `item` acts on: the whole selection when it is part of it, as in Finder.
    func targets(of item: FileItem) -> [FileItem] {
        isSelected(item) ? items.filter(isSelected) : [item]
    }

    // MARK: Viewer

    /// Opens the focused file full screen; the selection narrows to it.
    func toggleViewer() {
        if isViewing {
            closeViewer()
        } else if let selectedIndex, !items[selectedIndex].isFolder {
            select(selectedIndex)
            isViewing = true
        }
    }

    func closeViewer() {
        isViewing = false
        isCropping = false
    }

    // MARK: Crop

    /// Opens the focused image in the viewer with a crop frame. False when it is not an
    /// image this app can write back.
    @discardableResult
    func startCrop() -> Bool {
        guard let index = selectedIndex, Crop.canCrop(items[index].url) else { return false }
        select(index)
        cropRect = Crop.full
        isViewing = true
        isCropping = true
        return true
    }

    func cancelCrop() {
        isCropping = false
    }

    /// Overwrites the image with the crop, like Preview. A copy of the original is kept
    /// so Cmd+Z can bring it back.
    func applyCrop() async {
        guard isCropping, let item = selectedItem else { return }
        let rect = cropRect
        isCropping = false
        guard rect != Crop.full else { return }
        do {
            let backup = try Self.backup(of: item.url)
            try await Crop.apply(rect, to: item.url)
            history.append(.edited([EditedImage(url: item.url, backup: backup)]))
        } catch {
            fail(error)
            return
        }
        refresh()
    }

    /// Turns images a quarter turn, overwriting them; one undo brings all the originals back.
    /// Items that are not images this app can write are left out.
    func rotate(_ targets: [FileItem], clockwise: Bool) async {
        let images = targets.filter { !$0.isFolder && Crop.canCrop($0.url) }
        guard !images.isEmpty else { return }
        await enqueue {
            var edited: [EditedImage] = []
            var failed: [String] = []
            for image in images {
                do {
                    let backup = try Self.backup(of: image.url)
                    try await Crop.rotate(image.url, clockwise: clockwise)
                    edited.append(EditedImage(url: image.url, backup: backup))
                } catch {
                    logger.error("rotate failed: \(errorCodes(error), privacy: .public)")
                    failed.append(image.name)
                }
            }
            if !edited.isEmpty { self.history.append(.edited(edited)) }
            self.refresh()
            if failed.count == 1 {
                self.showNotice("No se pudo girar \(failed[0]).")
            } else if failed.count > 1 {
                self.showNotice("No se pudieron girar \(failed.count) imágenes.")
            }
        }
    }

    private static func backup(of url: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "GrosView-undo/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func revert(_ images: [EditedImage]) {
        var reverted: [URL] = []
        for image in images {
            do {
                _ = try FileManager.default.replaceItemAt(image.url, withItemAt: image.backup)
                reverted.append(image.url)
            } catch {
                fail(error)
            }
        }
        guard let parent = reverted.first?.deletingLastPathComponent() else { return }
        if parent.path == folder?.path { refresh() } else { open(parent) }
        setSelection(Set(reverted.map(\.path)))
    }

    // MARK: Delete and undo

    /// Moves the selected files to the Trash; in the viewer, only the one shown.
    /// The key never deletes folders; only the context menu does (see `delete`).
    func deleteSelected() async {
        await delete(items.enumerated()
            .filter { index, item in !item.isFolder && (isViewing ? index == selectedIndex : selection.contains(item.id)) }
            .map(\.element))
    }

    /// Moves items, folders included, to the Trash. The grid and the viewer move on at once and
    /// the moves run one after another in the background, so deleting goes as fast as the keys are pressed.
    func delete(_ doomed: [FileItem]) async {
        let removed = Set(doomed.map(\.id))
        let targets = items.enumerated()
            .filter { removed.contains($0.element.id) }
            .map { (index: $0.offset, item: $0.element) }
        guard let firstIndex = targets.first?.index else { return }

        let focusedID = selectedItem?.id
        items.removeAll { removed.contains($0.id) }
        if let focusedID, selection.isDisjoint(with: removed) {
            // Deleted from the menu without being selected: the selection stays as it was.
            selectedIndex = items.firstIndex { $0.id == focusedID }
            anchorIndex = selectedIndex
            await enqueue { await self.moveToTrash(targets) }
            return
        }
        selection.subtract(removed)
        // Every item before `firstIndex` is still there, so it is a valid start for both searches.
        if isViewing, let next = fileIndex(from: firstIndex, forward: true) ?? fileIndex(from: firstIndex - 1, forward: false) {
            select(next)
        } else {
            isViewing = false
            if items.isEmpty { clearSelection() } else { select(min(firstIndex, items.count - 1)) }
        }

        await enqueue { await self.moveToTrash(targets) }
    }

    /// Runs `job` after every trash and drop already started, so they reach the disk and the
    /// undo history in the order they were made.
    private func enqueue(_ job: @escaping @MainActor () async -> Void) async {
        pendingFileJobs += 1
        revision += 1
        let previous = fileQueue
        let task = Task {
            await previous?.value
            await job()
            pendingFileJobs -= 1
        }
        fileQueue = task
        await task.value
    }

    private func moveToTrash(_ targets: [(index: Int, item: FileItem)]) async {
        var trashed: [TrashedFile] = []
        var failed: [FileItem] = []
        for (index, item) in targets {
            do {
                if let location = try await Self.trash(item.url) {
                    trashed.append(TrashedFile(original: item.url, trashed: location, index: index, isFolder: item.isFolder))
                }
            } catch {
                logger.error("trash gave up: \(errorCodes(error), privacy: .public)")
                failed.append(item)
            }
        }
        if !trashed.isEmpty { history.append(.trashed(trashed)) }
        if targets.contains(where: \.item.isFolder) { reloadTree() }
        guard !failed.isEmpty else { return }
        // Whatever could not be moved is still on disk: show it again, and say so without
        // stopping the person (no alert), so deleting can go on at full speed.
        refresh()
        showNotice(failed.count == 1
            ? "No se pudo mover \(failed[0].name) a la papelera; sigue en su carpeta."
            : "No se pudieron mover \(failed.count) archivos a la papelera; siguen en su carpeta.")
    }

    /// A short message in the bottom bar that clears itself; unlike an alert it never blocks.
    private(set) var notice: String?

    private func showNotice(_ message: String.LocalizationValue) {
        let text = String(localized: message)
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(6))
            if notice == text { notice = nil }
        }
    }

    /// Moves one file to the Trash without any dialog, and never deletes it for good.
    /// Returns where it went, for undo. Cloud providers can refuse both the Trash and a move
    /// out of their folder (Dropbox answers "feature unsupported", sometimes only for a moment):
    /// then the file is copied into the Trash and the original deleted, and failing all three,
    /// everything is tried again shortly.
    @concurrent
    private static func trash(_ url: URL) async throws -> URL? {
        var lastError: Error = CocoaError(.fileWriteUnknown)
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(400 * attempt)) }
            #if !DEMO
            do {
                var location: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &location)
                return location as URL?
            } catch {
                lastError = error
                logger.notice("trashItem failed, attempt \(attempt, privacy: .public): \(errorCodes(error), privacy: .public)")
            }
            #endif
            do {
                return try moveIntoTrashFolder(url)
            } catch {
                lastError = error
                logger.notice("move into Trash failed, attempt \(attempt, privacy: .public): \(errorCodes(error), privacy: .public)")
            }
            do {
                return try copyIntoTrashFolder(url)
            } catch {
                lastError = error
                logger.notice("copy into Trash failed, attempt \(attempt, privacy: .public): \(errorCodes(error), privacy: .public)")
            }
        }
        throw lastError
    }

    nonisolated static func moveIntoTrashFolder(_ url: URL) throws -> URL {
        try placeInTrash(url) { try coordinatedMove(url, to: $0) }
    }

    /// Last resort for folders that refuse moves out (Dropbox).
    nonisolated static func copyIntoTrashFolder(_ url: URL) throws -> URL {
        try placeInTrash(url) { try copyThenRemove(url, to: $0) }
    }

    /// Coordinated move, so a cloud provider sees it and hands over the file first.
    /// Fails if `destination` exists: nothing is ever replaced.
    private nonisolated static func coordinatedMove(_ url: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: Error?
        coordinator.coordinate(
            writingItemAt: url, options: .forMoving,
            writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { source, target in
            do {
                try FileManager.default.moveItem(at: source, to: target)
                coordinator.item(at: source, didMoveTo: target)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    /// Coordinated copy, so a cloud provider hands over the file first. Fails if `destination` exists.
    private nonisolated static func coordinatedCopy(_ url: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var copyError: Error?
        coordinator.coordinate(
            readingItemAt: url, options: [],
            writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { readable, target in
            do {
                try FileManager.default.copyItem(at: readable, to: target)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
    }

    /// For folders that refuse moves out (Dropbox): copy, then delete the original. The original
    /// is only deleted once the copy is complete, so the item is never lost. Fails if `destination`
    /// exists, or if the original cannot be deleted (checked first, so nothing is copied for nothing).
    private nonisolated static func copyThenRemove(_ url: URL, to destination: URL) throws {
        guard FileManager.default.isDeletableFile(atPath: url.path), !isSystemFolder(url) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var copyError: Error?
        coordinator.coordinate(
            readingItemAt: url, options: [],
            writingItemAt: url, options: .forDeleting,
            error: &coordinationError
        ) { readable, deletable in
            do {
                try FileManager.default.copyItem(at: readable, to: destination)
            } catch {
                copyError = error
                return
            }
            var doomed = deletable
            if isFolder {
                // Deleting a folder starts with its content, so one macOS protects would end up
                // empty. Renaming it is refused as a whole: find out that way, with it intact.
                doomed = deletable.deletingLastPathComponent()
                    .appending(path: ".\(deletable.lastPathComponent)-\(UUID().uuidString)", directoryHint: .isDirectory)
                do {
                    try FileManager.default.moveItem(at: deletable, to: doomed)
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    copyError = error
                    return
                }
            }
            do {
                try FileManager.default.removeItem(at: doomed)
            } catch {
                if isFolder {
                    // It can have lost part of its content: keep the complete copy, and put
                    // what is left back under its name.
                    try? FileManager.default.moveItem(at: doomed, to: deletable)
                } else {
                    // A file that fails to delete is still whole: drop the copy, so it is not left twice.
                    try? FileManager.default.removeItem(at: destination)
                }
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
    }

    /// The home folder and the ones macOS keeps in it (Movies, Pictures, Desktop...). It refuses
    /// to move them, but not to delete their content.
    nonisolated static func isSystemFolder(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let names = ["Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public"]
        let path = url.standardizedFileURL.path
        return path == home.path || names.contains { path == home.appending(path: $0).path }
    }

    /// Runs `place` with "photo.jpg", then "photo 2.jpg", "photo 3.jpg"... in the Trash, as Finder
    /// names them, until one is free. Without Full Disk Access the Trash cannot be listed, so a
    /// taken name only shows up as the error the move or copy returns.
    private nonisolated static func placeInTrash(_ url: URL, _ place: (URL) throws -> Void) throws -> URL {
        let folder = try trashFolder(for: url)
        let name = url.lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let pathExtension = (name as NSString).pathExtension
        for number in 1...500 {
            let candidate = number == 1 ? name
                : pathExtension.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(pathExtension)"
            let destination = folder.appending(path: candidate)
            do {
                try place(destination)
                return destination
            } catch where isNameTaken(error) {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private nonisolated static func isNameTaken(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == CocoaError.fileWriteFileExists.rawValue { return true }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EEXIST) { return true }
        return (nsError.userInfo[NSUnderlyingErrorKey] as? Error).map(isNameTaken) ?? false
    }

    /// The Trash for the file's volume. Cloud folders (Dropbox, Google Drive) have none of their own
    /// and macOS answers "feature unsupported" for them: they use the person's Trash, ~/.Trash.
    private nonisolated static func trashFolder(for url: URL) throws -> URL {
        #if DEMO
        Demo.trashFolder
        #else
        do {
            return try FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        } catch {
            return try FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        }
        #endif
    }

    /// Reverts the most recent deletion (all its files), drop, rename, favorite removal, crop or rotation.
    /// Waits for Trash moves and drops still running, so it always undoes the last thing done.
    func undo() async {
        await fileQueue?.value
        guard !isCropping, let last = history.popLast() else { return }
        defer { revision += 1 }
        switch last {
        case let .trashed(files):
            restore(files)
        case let .moved(moves):
            await moveBack(moves)
        case let .copied(copies):
            await trashCopies(copies)
        case let .unfavorited(url, index):
            favorites.add(url, at: index)
        case let .createdFolder(url):
            await removeCreatedFolder(url)
        case let .edited(images):
            revert(images)
        }
    }

    /// Puts trashed files back in their folder and positions, and selects them.
    /// Moves a trashed file back. A cloud folder that refuses a move in gets a copy instead,
    /// and only then is the Trash copy removed.
    private static func putBack(_ trashed: URL, to original: URL) throws {
        do {
            try FileManager.default.moveItem(at: trashed, to: original)
        } catch {
            logger.notice("put back by move failed: \(errorCodes(error), privacy: .public)")
            try FileManager.default.copyItem(at: trashed, to: original)
            try? FileManager.default.removeItem(at: trashed)
        }
    }

    private func restore(_ files: [TrashedFile]) {
        var restored: [TrashedFile] = []
        for file in files {
            do {
                try Self.putBack(file.trashed, to: file.original)
                restored.append(file)
            } catch {
                logger.error("put back gave up: \(errorCodes(error), privacy: .public)")
                showNotice("No se pudo devolver \(file.original.lastPathComponent) desde la papelera; sigue allí.")
            }
        }
        guard let first = restored.first else { return }
        if restored.contains(where: \.isFolder) { reloadTree() }
        let parent = first.original.deletingLastPathComponent()
        if parent.path == folder?.path {
            // Ascending: each index is a position in the list as it was before the deletion.
            for file in restored.sorted(by: { $0.index < $1.index }) {
                let modified = try? file.original.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                items.insert(FileItem(url: file.original, isFolder: file.isFolder, modified: modified), at: min(file.index, items.count))
            }
        } else {
            open(parent)
        }
        setSelection(Set(restored.map(\.original.path)))
    }

    // MARK: Drags to other apps

    /// After a drag from the grid ends.
    func dragEnded(_ outcome: FileDrag.Outcome) {
        refreshAll()
        if !outcome.notDownloaded.isEmpty {
            let count = outcome.notDownloaded.count
            showNotice(count == 1
                ? "\(outcome.notDownloaded[0].name) se está descargando de la nube; vuelve a arrastrarlo en un momento."
                : "\(count) archivos se están descargando de la nube; vuelve a arrastrarlos en un momento.")
            Task { await DragCopies.prepare(outcome.notDownloaded) }
        }
        if outcome.moved { Task { await finishMove(outcome.copies) } }
    }

    /// Finder moved the copies it was given: their originals go to the Trash, which completes the
    /// move and can be undone. An original whose copy is still here was not moved, and stays.
    func finishMove(_ copies: [(original: FileItem, copy: URL)]) async {
        var waiting = copies
        // Finder can go on for a while after the drop.
        for _ in 0..<20 where !waiting.isEmpty {
            let gone = waiting.filter { !FileManager.default.fileExists(atPath: $0.copy.path) }
            waiting.removeAll { pair in gone.contains { $0.copy == pair.copy } }
            if !gone.isEmpty { await delete(gone.map(\.original)) }
            if !waiting.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
        }
    }

    // MARK: Move and copy

    /// What dropping `dropped` on the folder `destination` moves (or copies). Dragging one of the selected
    /// items carries the whole selection, as in Finder. Leaves out what makes no sense to move:
    /// items already there, and a folder dropped into itself or one of its subfolders.
    func plannedMoves(_ dropped: [URL], into destination: URL) -> [FileMove] {
        let selected = items.filter { selection.contains($0.id) }.map(\.url)
        let selectedPaths = Set(selected.map(\.path))
        let sources = !dropped.isEmpty && dropped.allSatisfy { selectedPaths.contains($0.path) } ? selected : dropped
        let target = destination.resolvingSymlinksInPath()
        var moves: [FileMove] = []
        for source in sources where source.isFileURL {
            // The parent is resolved, not the item: a link moves as itself.
            let parent = source.deletingLastPathComponent().resolvingSymlinksInPath()
            let resolved = parent.appending(path: source.lastPathComponent).path
            if target.path == resolved || target.path.hasPrefix(resolved + "/") { continue }
            guard parent.path != target.path else { continue }
            moves.append(FileMove(from: source, to: target.appending(path: source.lastPathComponent)))
        }
        return moves
    }

    /// Moves (or copies) the items of a drop, in the background after any trash or drop still
    /// running. Nothing is replaced: an item whose name is taken at the destination stays, with a notice.
    func transfer(_ moves: [FileMove], copying: Bool = false) async {
        guard !moves.isEmpty else { return }
        beginProgress(copying ? .copy : .move, moves)
        await enqueue { await self.perform(moves, copying: copying) }
    }

    /// Shown from the drop itself, even while it waits for earlier work.
    private func beginProgress(_ kind: TransferProgress.Kind, _ moves: [FileMove]) {
        if let current = transferProgress, !current.isFinished {
            transferProgress?.total += moves.count
        } else {
            transferProgress = TransferProgress(kind: kind, place: Self.place(of: moves), total: moves.count)
        }
    }

    private static func place(of moves: [FileMove]) -> String {
        moves.first.map { Locations.name(for: $0.to.deletingLastPathComponent()) } ?? ""
    }

    /// Counts one item. The finished panel stays for a moment, so quick moves are seen too.
    private func advanceProgress(succeeded: Bool) {
        transferProgress?.processed += 1
        if succeeded { transferProgress?.succeeded += 1 }
        guard let finished = transferProgress, finished.isFinished else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            // Not if another drop joined or replaced it meanwhile.
            if transferProgress == finished { transferProgress = nil }
        }
    }

    private func perform(_ moves: [FileMove], copying: Bool) async {
        var done: [FileMove] = []
        var taken: [String] = []
        var failed: [String] = []
        transferProgress?.kind = copying ? .copy : .move
        transferProgress?.place = Self.place(of: moves)
        for move in moves {
            #if DEMO
            // At the pace of a cloud folder, so the panel can be read.
            try? await Task.sleep(for: .milliseconds(110))
            #endif
            let doneBefore = done.count
            defer { advanceProgress(succeeded: done.count > doneBefore) }
            do {
                try await Self.relocate(move.from, to: move.to, copying: copying)
                done.append(move)
            } catch where Self.isNameTaken(error) {
                taken.append(move.from.lastPathComponent)
            } catch {
                logger.error("\(copying ? "copy" : "move", privacy: .public) gave up: \(errorCodes(error), privacy: .public)")
                failed.append(move.from.lastPathComponent)
            }
        }
        if !done.isEmpty { history.append(copying ? .copied(done) : .moved(done)) }
        if !copying { favorites.follow(done) }
        refresh()
        reloadTree()
        let place = Self.place(of: moves)
        if taken.count == 1 {
            showNotice(copying
                ? "Ya hay un elemento llamado \(taken[0]) en \(place); no se ha copiado."
                : "Ya hay un elemento llamado \(taken[0]) en \(place); no se ha movido.")
        } else if taken.count > 1 {
            showNotice(copying
                ? "\(taken.count) elementos no se han copiado: ya hay otros con el mismo nombre en \(place)."
                : "\(taken.count) elementos no se han movido: ya hay otros con el mismo nombre en \(place).")
        } else if failed.count == 1 {
            showNotice(copying ? "No se pudo copiar \(failed[0]) a \(place)." : "No se pudo mover \(failed[0]) a \(place).")
        } else if failed.count > 1 {
            showNotice(copying
                ? "No se pudieron copiar \(failed.count) elementos a \(place)."
                : "No se pudieron mover \(failed.count) elementos a \(place).")
        }
    }

    /// Undoes a copy: the copies go to the Trash, never deleted for good.
    private func trashCopies(_ copies: [FileMove]) async {
        for copy in copies {
            do {
                _ = try await Self.trash(copy.to)
            } catch {
                logger.error("trash copy gave up: \(errorCodes(error), privacy: .public)")
                showNotice("No se pudo quitar la copia de \(copy.to.lastPathComponent); sigue en su carpeta.")
            }
        }
        refresh()
        reloadTree()
    }

    /// Puts the items of a drop back where they were, and shows them there, selected.
    private func moveBack(_ moves: [FileMove]) async {
        var restored: [URL] = []
        beginProgress(.putBack, moves.map { FileMove(from: $0.to, to: $0.from) })
        for move in moves {
            let restoredBefore = restored.count
            defer { advanceProgress(succeeded: restored.count > restoredBefore) }
            do {
                try await Self.relocate(move.to, to: move.from)
                restored.append(move.from)
            } catch {
                logger.error("move back gave up: \(errorCodes(error), privacy: .public)")
                showNotice("No se pudo devolver \(move.from.lastPathComponent) a su carpeta.")
            }
        }
        favorites.follow(moves.filter { restored.contains($0.from) }.map { FileMove(from: $0.to, to: $0.from) })
        reloadTree()
        guard let parent = restored.first?.deletingLastPathComponent() else { return }
        if parent.path == folder?.path { refresh() } else { open(parent) }
        setSelection(Set(restored.map(\.path)))
    }

    /// Moves or copies one item, never replacing anything. A cloud folder that refuses the move
    /// (Dropbox) gets a copy instead, and only then is the original deleted.
    @concurrent
    private static func relocate(_ url: URL, to destination: URL, copying: Bool = false) async throws {
        // The disk ignores case: "Foto.jpg" is taken by the "foto.jpg" being renamed. If it is
        // another file after all, the move itself fails.
        let sameName = url.path.compare(destination.path, options: .caseInsensitive) == .orderedSame
        guard sameName || !FileManager.default.fileExists(atPath: destination.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        if copying {
            try coordinatedCopy(url, to: destination)
            return
        }
        do {
            try coordinatedMove(url, to: destination)
        } catch where !isNameTaken(error) {
            logger.notice("move failed, copying: \(errorCodes(error), privacy: .public)")
            try copyThenRemove(url, to: destination)
        }
    }

    // MARK: Rename

    /// Opens the name prompt for an item.
    func promptRename(_ item: FileItem) {
        newName = Self.editableName(of: item)
        renaming = item
    }

    func cancelRename() {
        renaming = nil
    }

    /// The name without its extension, which renaming keeps; folders have none.
    private static func editableName(of item: FileItem) -> String {
        item.isFolder ? item.name : (item.name as NSString).deletingPathExtension
    }

    /// Renames an item, keeping its extension. Nothing is replaced: a name in use or not valid
    /// gets a notice instead.
    func rename(_ item: FileItem, to newName: String) async {
        let typed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != Self.editableName(of: item) else { return }
        guard !typed.isEmpty, !typed.contains("/") else {
            showNotice("El nombre \(newName) no es válido.")
            return
        }
        guard !typed.hasPrefix(".") else {
            showNotice("Un nombre que empieza por punto ocultaría el elemento.")
            return
        }
        let pathExtension = item.isFolder ? "" : item.url.pathExtension
        let name = pathExtension.isEmpty ? typed : "\(typed).\(pathExtension)"
        let move = FileMove(from: item.url, to: item.url.deletingLastPathComponent().appending(path: name))
        await enqueue {
            do {
                try await Self.relocate(move.from, to: move.to)
            } catch where Self.isNameTaken(error) {
                self.showNotice("Ya hay un elemento llamado \(name) en esta carpeta.")
                return
            } catch {
                logger.error("rename gave up: \(errorCodes(error), privacy: .public)")
                self.showNotice("No se pudo cambiar el nombre de \(item.name).")
                return
            }
            self.history.append(.moved([move]))
            self.favorites.follow([move])
            self.refresh()
            if item.isFolder { self.reloadTree() }
            if let index = self.items.firstIndex(where: { $0.id == move.to.path }) { self.select(index) }
        }
    }

    // MARK: New folder

    /// Opens the name prompt for a new folder in the current one, with the first free
    /// "carpeta sin título" name, as Finder names them.
    func promptNewFolder() {
        guard folder != nil else { return }
        let base = String(localized: "carpeta sin título")
        // Names compared without case: the disk ignores it.
        let taken = Set(items.map { $0.name.lowercased() })
        newFolderName = taken.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) } : base
    }

    /// Creates the folder in the current one and selects it. Nothing is replaced: a name in
    /// use, or one the folder could not be seen by (empty, with "/", starting with a dot),
    /// gets a notice instead. Undo removes the folder again.
    func createFolder(named typed: String) {
        guard let folder else { return }
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else {
            showNotice("El nombre de carpeta \(typed) no es válido.")
            return
        }
        guard !name.hasPrefix(".") else {
            showNotice("Un nombre que empieza por punto dejaría la carpeta oculta.")
            return
        }
        let url = folder.appending(path: name, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } catch where Self.isNameTaken(error) {
            showNotice("Ya hay un elemento llamado \(name) en esta carpeta.")
            return
        } catch {
            fail(error)
            return
        }
        history.append(.createdFolder(url))
        refresh()
        reloadTree()
        // By name: listings can spell the folder's path differently (/var is /private/var).
        if let index = items.firstIndex(where: { $0.name == name }) { select(index) }
    }

    /// Undoes a new folder: deleted while still empty, otherwise moved to the Trash with
    /// whatever was put in it, never deleted for good.
    private func removeCreatedFolder(_ url: URL) async {
        // rmdir only ever removes an empty folder.
        if rmdir(url.path) != 0 {
            do {
                _ = try await Self.trash(url)
            } catch {
                logger.error("trash new folder gave up: \(errorCodes(error), privacy: .public)")
                showNotice("No se pudo quitar la carpeta \(url.lastPathComponent); sigue en su sitio.")
                return
            }
        }
        refresh()
        reloadTree()
    }

    // MARK: Favorites

    /// Removes a sidebar shortcut. The folder on disk is not touched.
    func removeFavorite(_ url: URL) {
        if let index = favorites.remove(url) {
            history.append(.unfavorited(url, index: index))
        }
    }

    /// Ctrl+Cmd+T: the folder selected in the grid, otherwise the folder being shown.
    func addSelectionToFavorites(sidebarFocused: Bool) {
        let target = !sidebarFocused && selectedItem?.isFolder == true ? selectedItem?.target : folder
        if let target { favorites.add(target) }
    }

    // MARK: Sidebar

    func isExpanded(_ url: URL) -> Bool {
        expanded.contains(url.path)
    }

    func setExpanded(_ url: URL, _ value: Bool) {
        if value {
            expanded.insert(url.path)
            // Reload on every expand so the tree picks up folders created since.
            loadSubfolders(of: url)
        } else {
            expanded.remove(url.path)
        }
    }

    /// Expands the tree from `root` down to the parent of `path`, so the folder's row shows.
    func reveal(_ path: String, under root: String) {
        guard path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { return }
        var ancestor = URL(filePath: root, directoryHint: .isDirectory)
        if !isExpanded(ancestor) { setExpanded(ancestor, true) }
        for component in path.dropFirst(root.count).split(separator: "/").dropLast() {
            ancestor.append(path: String(component), directoryHint: .isDirectory)
            if !isExpanded(ancestor) { setExpanded(ancestor, true) }
        }
    }

    /// Re-reads every expanded folder, after folders moved.
    private func reloadTree() {
        for path in expanded { loadSubfolders(of: URL(filePath: path)) }
    }

    /// Lists a folder's subfolders for the sidebar, off the main thread.
    @discardableResult
    private func loadSubfolders(of url: URL) -> Task<Void, Never> {
        let path = url.path
        expansions[path]?.cancel()
        let task = Task {
            let folders = (try? await Self.readContents(of: url))?.filter(\.isFolder).map(\.url) ?? []
            guard !Task.isCancelled else { return }
            if subfolders[path] != folders { subfolders[path] = folders }
            expansions[path] = nil
        }
        expansions[path] = task
        return task
    }

    // MARK: Helpers

    /// First file (not folder) index starting at `start`, walking forward or backward.
    private func fileIndex(from start: Int, forward: Bool) -> Int? {
        stride(from: start, to: forward ? items.count : -1, by: forward ? 1 : -1)
            .first { !items[$0].isFolder }
    }

    private func fail(_ error: Error) {
        logger.error("\(errorCodes(error), privacy: .public)")
        isViewing = false
        errorMessage = error.localizedDescription
    }

    /// Visible items of a folder: subfolders first, then files, in Finder name order.
    /// Packages (.app, .photoslibrary...) count as files; links to folders count as folders.
    @concurrent
    private static func readContents(of folder: URL) async throws -> [FileItem] {
        try contents(of: folder)
    }

    nonisolated static func contents(of folder: URL) throws -> [FileItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey]
        // Also prefetched for the details and list views (see FileInfo).
        let prefetch = Array(keys.union(FileInfo.keys))
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: prefetch, options: .skipsHiddenFiles)
            .map { url in
                var values = try? url.resourceValues(forKeys: keys)
                let isLink = values?.isSymbolicLink == true
                if isLink { values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: keys) }
                let isFolder = values?.isDirectory == true && values?.isPackage != true
                return FileItem(url: url, isFolder: isFolder, isLink: isLink, modified: values?.contentModificationDate)
            }
            .sorted { a, b in
                a.isFolder != b.isFolder ? a.isFolder : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }
}

/// "domain code, underlying domain code": enough to diagnose, without file names.
nonisolated private func errorCodes(_ error: Error) -> String {
    let nsError = error as NSError
    let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
    return "\(nsError.domain) \(nsError.code), underlying \(underlying?.domain ?? "-") \(underlying?.code ?? 0)"
}
