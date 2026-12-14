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
    }

    /// Undoable changes, newest last. Cmd+Z reverts them in reverse order.
    private enum Change {
        /// One backspace: every file it trashed comes back with one undo.
        case trashed([TrashedFile])
        /// One drop: every item it moved goes back with one undo.
        case moved([FileMove])
        /// One Cmd drop: every copy it made goes to the Trash with one undo.
        case copied([FileMove])
        case unfavorited(URL, index: Int)
        /// The image was overwritten by a crop; `backup` holds the original.
        case cropped(URL, backup: URL)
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
    /// Name typed for a new folder; set while the name prompt is shown.
    var newFolderName: String?

    private(set) var expanded: Set<String> = []
    private(set) var subfolders: [String: [URL]] = [:]
    private var history: [Change] = []
    #if DEMO
    /// Demo recording only: the sidebar row drawn as hovered, and the scripted rubber band.
    var demoHoverRow: SidebarRowID?
    var demoMarquee: DemoMarquee?
    #endif
    /// Trash moves and drops run one after another in the background; each new one waits for this.
    private var fileQueue: Task<Void, Never>?
    /// Folder listing started from the UI; a newer one cancels it. Kept so tests can wait for it.
    private var navigation: Task<Void, Never>?
    /// Sidebar subfolder listings still running.
    private var expansions: [Task<Void, Never>] = []
    private var pendingFileJobs = 0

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
            expansions = []
            for task in running { await task.value }
        }
    }

    /// Like `refresh`, but lists the folder off the main thread (back from another app).
    func refreshInBackground() async {
        guard let folder, let fresh = try? await Self.readContents(of: folder), folder == self.folder else { return }
        apply(fresh)
    }

    private func show(_ url: URL, _ contents: [FileItem]) {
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
        if selectedItem == nil { isViewing = false }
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
            history.append(.cropped(item.url, backup: backup))
        } catch {
            fail(error)
            return
        }
        refresh()
    }

    private static func backup(of url: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "GrosView-undo/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func uncrop(_ url: URL, backup: URL) {
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: backup)
        } catch {
            fail(error)
            return
        }
        if url.deletingLastPathComponent().path == folder?.path { refresh() } else { open(url.deletingLastPathComponent()) }
        if let index = items.firstIndex(where: { $0.id == url.path }) { select(index) }
    }

    // MARK: Delete and undo

    /// Moves the selected files to the Trash; in the viewer, only the one shown.
    /// Folders are never deleted. The grid and the viewer move on at once and the moves run
    /// one after another in the background, so deleting goes as fast as the keys are pressed.
    func deleteSelected() async {
        let targets = items.enumerated()
            .filter { index, item in !item.isFolder && (isViewing ? index == selectedIndex : selection.contains(item.id)) }
            .map { (index: $0.offset, item: $0.element) }
        guard let firstIndex = targets.first?.index else { return }

        let removed = Set(targets.map(\.item.id))
        items.removeAll { removed.contains($0.id) }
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
                    trashed.append(TrashedFile(original: item.url, trashed: location, index: index))
                }
            } catch {
                logger.error("trash gave up: \(errorCodes(error), privacy: .public)")
                failed.append(item)
            }
        }
        if !trashed.isEmpty { history.append(.trashed(trashed)) }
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

    private func showNotice(_ text: String) {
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
        guard FileManager.default.isDeletableFile(atPath: url.path) else {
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
            do {
                try FileManager.default.removeItem(at: deletable)
            } catch {
                // A file that fails to delete is still whole: drop the copy, so it is not left twice.
                // A folder can lose part of its content before failing: keep the complete copy.
                if !isFolder { try? FileManager.default.removeItem(at: destination) }
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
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

    /// Reverts the most recent deletion (all its files), drop, favorite removal or crop.
    /// Waits for Trash moves and drops still running, so it always undoes the last thing done.
    func undo() async {
        await fileQueue?.value
        guard !isCropping, let last = history.popLast() else { return }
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
        case let .cropped(url, backup):
            uncrop(url, backup: backup)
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
        let parent = first.original.deletingLastPathComponent()
        if parent.path == folder?.path {
            // Ascending: each index is a position in the list as it was before the deletion.
            for file in restored.sorted(by: { $0.index < $1.index }) {
                let modified = try? file.original.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                items.insert(FileItem(url: file.original, isFolder: false, modified: modified), at: min(file.index, items.count))
            }
        } else {
            open(parent)
        }
        setSelection(Set(restored.map(\.original.path)))
    }

    // MARK: Move and copy

    /// What dropping `dropped` on the folder `destination` moves (or copies). Dragging one of the selected
    /// items carries the whole selection, as in Finder. Empty when the drop makes no sense:
    /// everything is already there, or a folder would go into itself or one of its subfolders.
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
            if target.path == resolved || target.path.hasPrefix(resolved + "/") { return [] }
            guard parent.path != target.path else { continue }
            moves.append(FileMove(from: source, to: target.appending(path: source.lastPathComponent)))
        }
        return moves
    }

    /// Moves (or copies) the items of a drop, in the background after any trash or drop still
    /// running. Nothing is replaced: an item whose name is taken at the destination stays, with a notice.
    func transfer(_ moves: [FileMove], copying: Bool = false) async {
        guard !moves.isEmpty else { return }
        await enqueue { await self.perform(moves, copying: copying) }
    }

    private func perform(_ moves: [FileMove], copying: Bool) async {
        var done: [FileMove] = []
        var taken: [String] = []
        var failed: [String] = []
        for move in moves {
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
        refresh()
        reloadTree()
        let place = moves.first.map { Locations.name(for: $0.to.deletingLastPathComponent()) } ?? ""
        let (done1, verb) = copying ? ("copiado", "copiar") : ("movido", "mover")
        if taken.count == 1 {
            showNotice("Ya hay un elemento llamado \(taken[0]) en \(place); no se ha \(done1).")
        } else if taken.count > 1 {
            showNotice("\(taken.count) elementos no se han \(done1): ya hay otros con el mismo nombre en \(place).")
        } else if failed.count == 1 {
            showNotice("No se pudo \(verb) \(failed[0]) a \(place).")
        } else if failed.count > 1 {
            showNotice("No se pudieron \(verb) \(failed.count) elementos a \(place).")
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
        for move in moves {
            do {
                try await Self.relocate(move.to, to: move.from)
                restored.append(move.from)
            } catch {
                logger.error("move back gave up: \(errorCodes(error), privacy: .public)")
                showNotice("No se pudo devolver \(move.from.lastPathComponent) a su carpeta.")
            }
        }
        reloadTree()
        guard let parent = restored.first?.deletingLastPathComponent() else { return }
        if parent.path == folder?.path { refresh() } else { open(parent) }
        setSelection(Set(restored.map(\.path)))
    }

    /// Moves or copies one item, never replacing anything. A cloud folder that refuses the move
    /// (Dropbox) gets a copy instead, and only then is the original deleted.
    @concurrent
    private static func relocate(_ url: URL, to destination: URL, copying: Bool = false) async throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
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

    // MARK: New folder

    /// Opens the name prompt for a new folder in the current one, with the first free
    /// "carpeta sin título" name, as Finder names them.
    func promptNewFolder() {
        guard folder != nil else { return }
        let base = "carpeta sin título"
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
    private func loadSubfolders(of url: URL) {
        expansions.append(Task {
            let folders = (try? await Self.readContents(of: url))?.filter(\.isFolder).map(\.url) ?? []
            subfolders[url.path] = folders
        })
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
