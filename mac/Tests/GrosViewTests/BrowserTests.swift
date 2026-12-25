import Foundation
import Testing
@testable import GrosView

/// Each test gets a temp folder: `sub/`, `a.jpg`, `b.jpg`, `c.jpg`, and its own favorites store.
/// Deletions go to the real Trash, so every test undoes them before it ends.
@Suite final class BrowserTests {
    let folder: URL
    let suiteName = "GrosViewTests-\(UUID().uuidString)"
    let defaults: UserDefaults
    let browser: Browser

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        browser = Browser(favorites: Favorites(defaults: defaults))
        folder = FileManager.default.temporaryDirectory.appending(path: "GrosViewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "sub"), withIntermediateDirectories: true)
        for name in ["a.jpg", "b.jpg", "c.jpg"] {
            try Data().write(to: folder.appending(path: name))
        }
        browser.open(folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private var names: [String] { browser.items.map(\.name) }
    private var selectedName: String? { browser.selectedItem?.name }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: name).path)
    }

    @Test func `lists folders first, then files by name`() async {
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(browser.selectedIndex == 0)
    }

    @Test func `grid arrows move by item and by row`() async {
        browser.columns = 3 // rows: [sub a b] [c]
        browser.select(1)
        browser.move(.down)
        #expect(selectedName == "c.jpg")
        browser.move(.up)
        #expect(selectedName == "sub")
        browser.move(.left)
        #expect(selectedName == "sub")
        browser.select(2)
        browser.move(.down) // no item under b.jpg: lands on the last one
        #expect(selectedName == "c.jpg")
        browser.move(.right)
        #expect(selectedName == "c.jpg")
    }

    @Test func `delete selects next and undo restores file, position and selection`() async {
        browser.select(2)
        await browser.deleteSelected()
        #expect(names == ["sub", "a.jpg", "c.jpg"])
        #expect(selectedName == "c.jpg")
        #expect(!exists("b.jpg"))

        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(selectedName == "b.jpg")
        #expect(exists("b.jpg"))
        #expect(!browser.canUndo)
    }

    @Test func `viewer steps over files only and closes when none are left`() async {
        browser.select(0)
        browser.toggleViewer()
        #expect(!browser.isViewing, "folders do not open in the viewer")

        browser.select(1)
        browser.toggleViewer()
        #expect(browser.isViewing)
        browser.move(.left)
        #expect(selectedName == "a.jpg", "no file before a.jpg")
        browser.move(.right)
        browser.move(.down)
        #expect(selectedName == "c.jpg")

        await browser.deleteSelected()
        #expect(selectedName == "b.jpg")
        await browser.deleteSelected()
        #expect(selectedName == "a.jpg")
        await browser.deleteSelected()
        #expect(!browser.isViewing)
        #expect(selectedName == "sub")

        await browser.undo()
        await browser.undo()
        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(selectedName == "c.jpg")
    }

    @Test func `folders are never deleted`() async {
        browser.select(0)
        await browser.deleteSelected()
        #expect(exists("sub"))
        #expect(!browser.canUndo)
    }

    @Test func `undo from another folder goes back to the file's folder`() async {
        browser.select(1)
        await browser.deleteSelected()
        browser.open(folder.appending(path: "sub"))
        await browser.undo()
        // Listings resolve /var to /private/var, so compare names, not full paths.
        #expect(browser.folder?.lastPathComponent == folder.lastPathComponent)
        #expect(selectedName == "a.jpg")
    }

    @Test func `entering a folder expands its parent in the sidebar, going up reselects it`() async {
        browser.openSelected() // sub
        await browser.finishLoading()
        #expect(browser.folder?.lastPathComponent == "sub")
        #expect(browser.isExpanded(folder))
        #expect(browser.subfolders[folder.path]?.map(\.lastPathComponent) == ["sub"])

        browser.goUp()
        await browser.finishLoading()
        #expect(browser.folder?.lastPathComponent == folder.lastPathComponent)
        #expect(selectedName == "sub")
    }
}

extension BrowserTests {
    private var favoriteNames: [String] { browser.favorites.urls.map(\.lastPathComponent) }

    @Test func `favorites start with the standard folders`() async {
        #expect(browser.favorites.urls.map(\.path) == Favorites.defaultFolders.map(\.path))
    }

    @Test func `favorites accept folders only, once each, and persist`() async {
        let sub = folder.appending(path: "sub")
        browser.favorites.add(sub, at: 0)
        browser.favorites.add(sub)
        browser.favorites.add(folder.appending(path: "a.jpg"))
        #expect(favoriteNames.first == "sub")
        #expect(favoriteNames.filter { $0 == "sub" }.count == 1)
        #expect(!favoriteNames.contains("a.jpg"))

        let reloaded = Favorites(defaults: defaults)
        #expect(reloaded.urls.map(\.path) == browser.favorites.urls.map(\.path))
    }

    @Test func `favorites reorder and persist`() async {
        let before = browser.favorites.urls
        browser.favorites.move(fromOffsets: [0], toOffset: before.count)
        #expect(browser.favorites.urls == Array(before.dropFirst()) + [before[0]])
        #expect(Favorites(defaults: defaults).urls == browser.favorites.urls)
    }

    @Test func `removing a favorite keeps the folder on disk and undo puts it back in place`() async {
        let sub = folder.appending(path: "sub")
        browser.favorites.add(sub, at: 1)
        let before = browser.favorites.urls

        browser.removeFavorite(sub)
        #expect(!browser.favorites.contains(sub))
        #expect(exists("sub"))

        await browser.undo()
        #expect(browser.favorites.urls == before)
    }

    @Test func `undo reverts file deletions and favorite removals in reverse order`() async {
        let sub = folder.appending(path: "sub")
        browser.favorites.add(sub)
        browser.select(1)
        await browser.deleteSelected() // a.jpg
        browser.removeFavorite(sub)

        await browser.undo()
        #expect(browser.favorites.contains(sub))
        #expect(!exists("a.jpg"))
        await browser.undo()
        #expect(exists("a.jpg"))
        #expect(!browser.canUndo)
    }

    @Test func `add to favorites takes the selected grid folder, else the current folder`() async {
        browser.select(0) // sub
        browser.addSelectionToFavorites(sidebarFocused: false)
        #expect(favoriteNames.last == "sub")

        browser.select(1) // a.jpg: falls back to the folder being shown
        browser.addSelectionToFavorites(sidebarFocused: false)
        #expect(favoriteNames.last == folder.lastPathComponent)
    }
}

extension BrowserTests {
    @Test func `a link to a folder lists as a folder and opens its target`() async throws {
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "link"),
            withDestinationURL: folder.appending(path: "sub")
        )
        browser.open(folder)
        #expect(names == ["link", "sub", "a.jpg", "b.jpg", "c.jpg"])
        let link = try #require(browser.items.first)
        #expect(link.isFolder && link.isLink)

        browser.select(0)
        browser.openSelected()
        await browser.finishLoading()
        #expect(browser.folder?.lastPathComponent == "sub")
    }

    @Test func `cloud storage folders show the provider name`() async {
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/CloudStorage")
        #expect(Locations.name(for: cloud.appending(path: "GoogleDrive-someone@example.com")) == "Google Drive")
        #expect(Locations.name(for: cloud.appending(path: "Dropbox")) == "Dropbox")
        #expect(Locations.symbol(for: cloud.appending(path: "Dropbox")) == "cloud")
    }
}

extension BrowserTests {
    private var selectedNames: Set<String> {
        Set(browser.items.filter { browser.isSelected($0) }.map(\.name))
    }

    @Test func `cmd click adds and removes, plain click selects one`() {
        browser.click(1)
        browser.click(3, command: true)
        #expect(selectedNames == ["a.jpg", "c.jpg"])
        browser.click(3, command: true) // clicking a selected item deselects it
        #expect(selectedNames == ["a.jpg"])
        browser.click(2)
        #expect(selectedNames == ["b.jpg"])
    }

    @Test func `multi-select mode toggles without cmd`() {
        browser.multiSelectMode = true
        browser.click(1)
        browser.click(2)
        #expect(selectedNames == ["sub", "a.jpg", "b.jpg"])
        browser.click(1)
        #expect(selectedNames == ["sub", "b.jpg"])
        #expect(browser.selectedItem.map { browser.isSelected($0) } != false, "focus is always a selected item")
    }

    @Test func `shift selects a range from the anchor`() {
        browser.click(1)
        browser.click(3, shift: true)
        #expect(selectedNames == ["a.jpg", "b.jpg", "c.jpg"])
        browser.click(0, shift: true) // range from the same anchor, the other way
        #expect(selectedNames == ["sub", "a.jpg"])
    }

    @Test func `shift arrows extend, plain arrows collapse`() {
        browser.columns = 4
        browser.select(1)
        browser.move(.right, extending: true)
        browser.move(.right, extending: true)
        #expect(selectedNames == ["a.jpg", "b.jpg", "c.jpg"])
        browser.move(.left)
        #expect(selectedNames == ["b.jpg"])
    }

    @Test func `select all, clear, and rubber band selection`() {
        browser.selectAll()
        #expect(browser.selection.count == 4)
        browser.clearSelection()
        #expect(browser.selection.isEmpty && browser.selectedItem == nil)
        browser.setSelection([browser.items[2].id, "/not/in/folder"]) // b.jpg, plus an id from elsewhere
        #expect(selectedNames == ["b.jpg"])
        #expect(browser.selection.count == 1)
        #expect(browser.selectedItem?.name == "b.jpg")
    }

    @Test func `deleting a selection trashes its files only, one undo restores them all`() async {
        browser.selectAll() // includes the folder "sub", which is never deleted
        await browser.deleteSelected()
        #expect(names == ["sub"])
        #expect(exists("sub") && !exists("a.jpg") && !exists("c.jpg"))

        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(selectedNames == ["a.jpg", "b.jpg", "c.jpg"])
        #expect(exists("a.jpg") && exists("b.jpg") && exists("c.jpg"))
        #expect(!browser.canUndo)
    }

    @Test func `opening the viewer narrows the selection to the focused file`() {
        browser.click(1)
        browser.click(2, command: true)
        browser.toggleViewer()
        #expect(browser.isViewing)
        #expect(selectedNames == ["b.jpg"])
    }
}

extension BrowserTests {
    @Test func `refresh picks up edits and removals made elsewhere, keeping the selection`() throws {
        browser.click(2) // b.jpg
        browser.click(3, command: true) // c.jpg
        let before = try #require(browser.items.first { $0.name == "b.jpg" }?.modified)

        // Another app edits b.jpg and deletes c.jpg.
        let b = folder.appending(path: "b.jpg")
        try Data("edited".utf8).write(to: b)
        try FileManager.default.setAttributes([.modificationDate: before.addingTimeInterval(60)], ofItemAtPath: b.path)
        try FileManager.default.removeItem(at: folder.appending(path: "c.jpg"))

        browser.refresh()
        #expect(names == ["sub", "a.jpg", "b.jpg"])
        #expect(selectedNames == ["b.jpg"])
        #expect(try #require(browser.items.first { $0.name == "b.jpg" }?.modified) > before)
    }
}

import ImageIO
import UniformTypeIdentifiers

extension BrowserTests {
    /// Left half red, right half blue, stored with the given EXIF orientation.
    private func writeImage(_ name: String, width: Int, height: Int, type: UTType, orientation: Int = 1) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let image = try #require(context.makeImage())
        let url = folder.appending(path: name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// Stored pixel size, EXIF orientation, and whether the pixel at `sampleX` (fraction of the width,
    /// middle row) is blue.
    private func inspect(_ url: URL, sampleX: Double = 0.5) throws -> (width: Int, height: Int, orientation: Int, sampleIsBlue: Bool) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // Draw the image so the sampled pixel lands on the 1x1 context.
        let x = -Int(Double(image.width) * sampleX)
        context.draw(image, in: CGRect(x: x, y: -image.height / 2, width: image.width, height: image.height))
        return (image.width, image.height, properties[kCGImagePropertyOrientation] as? Int ?? 1, pixel[2] > 200 && pixel[0] < 50)
    }

    @Test func `crop frame stays inside the image and above the minimum size`() {
        func close(_ a: CGRect, _ b: CGRect) -> Bool {
            [a.minX - b.minX, a.minY - b.minY, a.width - b.width, a.height - b.height].allSatisfy { abs($0) < 1e-9 }
        }
        let rect = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        #expect(close(Crop.adjust(rect, .topLeft, by: CGSize(width: -1, height: -1)), CGRect(x: 0, y: 0, width: 0.7, height: 0.7)))
        #expect(abs(Crop.adjust(rect, .right, by: CGSize(width: -1, height: 0)).width - Crop.minimumSize) < 1e-9)
        #expect(close(Crop.adjust(rect, .move, by: CGSize(width: 1, height: 1)), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)))
        // A side handle moves one edge only.
        #expect(close(Crop.adjust(rect, .bottom, by: CGSize(width: 0.3, height: 0.1)), CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.6)))
    }

    @Test func `cropping overwrites the image and undo restores the original`() async throws {
        let url = try writeImage("photo.png", width: 40, height: 20, type: .png)
        browser.open(folder)
        browser.select(try #require(browser.items.firstIndex { $0.name == "photo.png" }))
        #expect(browser.startCrop())
        #expect(browser.isViewing && browser.isCropping)

        browser.cropRect = CGRect(x: 0.5, y: 0, width: 0.5, height: 1) // the blue half
        await browser.applyCrop()
        #expect(!browser.isCropping)
        let cropped = try inspect(url)
        #expect(cropped.width == 20 && cropped.height == 20 && cropped.sampleIsBlue)

        await browser.undo()
        let restored = try inspect(url, sampleX: 0.25) // red quarter, gone from the crop
        #expect(restored.width == 40 && restored.height == 20 && !restored.sampleIsBlue)
    }

    @Test func `cropping a rotated photo works on what is shown and stores it upright`() async throws {
        // Stored 40x20, EXIF orientation 6: shown rotated a quarter turn, 20 wide by 40 tall.
        let url = try writeImage("turned.jpg", width: 40, height: 20, type: .jpeg, orientation: 6)
        browser.open(folder)
        browser.select(try #require(browser.items.firstIndex { $0.name == "turned.jpg" }))
        #expect(browser.startCrop())
        browser.cropRect = CGRect(x: 0, y: 0, width: 1, height: 0.5) // top half of what is shown
        await browser.applyCrop()

        let cropped = try inspect(url)
        #expect(cropped.width == 20 && cropped.height == 20)
        #expect(cropped.orientation == 1)
        await browser.undo()
    }

    @Test func `only images that can be written back can be cropped`() {
        #expect(Crop.canCrop(URL(filePath: "/x/photo.jpg")))
        #expect(Crop.canCrop(URL(filePath: "/x/photo.png")))
        #expect(!Crop.canCrop(URL(filePath: "/x/clip.mp4")))
        #expect(!Crop.canCrop(URL(filePath: "/x/notes.txt")))
        browser.select(0) // the folder "sub"
        #expect(!browser.startCrop())
    }
}

extension BrowserTests {
    @Test func `opening an image starts the crop tool instead of another app`() throws {
        _ = try writeImage("photo.png", width: 40, height: 20, type: .png)
        browser.open(folder)
        let index = try #require(browser.items.firstIndex { $0.name == "photo.png" })
        browser.openItem(at: index)
        #expect(browser.isViewing && browser.isCropping)
        #expect(browser.selectedItem?.name == "photo.png")
        browser.cancelCrop()
    }
}

extension BrowserTests {
    @Test func `rapid deletes are all trashed in order, none dropped`() async {
        browser.select(1) // a.jpg
        // Three presses in a row, none waiting for the previous move to finish.
        let presses = (0..<3).map { _ in Task { await browser.deleteSelected() } }
        for press in presses { await press.value }
        #expect(names == ["sub"])
        #expect(!exists("a.jpg") && !exists("b.jpg") && !exists("c.jpg"))

        await browser.undo()
        #expect(names == ["sub", "c.jpg"], "undo brings back the last one deleted")
        await browser.undo()
        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
    }

    @Test func `undo right after a delete waits for the move and reverts it`() async {
        browser.select(2) // b.jpg
        let delete = Task { await browser.deleteSelected() }
        let undo = Task { await browser.undo() }
        await delete.value
        await undo.value
        #expect(exists("b.jpg"))
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
    }

    @Test func `moving into the Trash folder directly picks a free name`() throws {
        let file = folder.appending(path: "a.jpg")
        let first = try Browser.moveIntoTrashFolder(file)
        try Data().write(to: file) // another file with the same name
        let second = try Browser.moveIntoTrashFolder(file)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        #expect(first.lastPathComponent == "a.jpg" || first.lastPathComponent.hasPrefix("a "))
        #expect(second != first)
        #expect(second.lastPathComponent.hasSuffix(".jpg"))
        #expect(!exists("a.jpg"))
    }
}

extension BrowserTests {
    @Test func `the sidebar highlights one row for a folder shown twice`() {
        let favorites = ["/Shared/Fotos", "/Shared/Fotos/Viaje"]
        let places = ["/", "/Users/me/Library/CloudStorage/Dropbox"]
        let fotosTree = SidebarRowID(section: .favorites, root: "/Shared/Fotos", path: "/Shared/Fotos")

        // Opened from elsewhere: the folder's own favorite wins over its row inside "Fotos".
        #expect(SidebarRowID.row(for: "/Shared/Fotos/Viaje", current: fotosTree, favorites: favorites, places: places)
            == SidebarRowID(section: .favorites, root: "/Shared/Fotos/Viaje", path: "/Shared/Fotos/Viaje"))
        // A clicked row stays the highlighted one.
        let clicked = SidebarRowID(section: .favorites, root: "/Shared/Fotos", path: "/Shared/Fotos/Viaje")
        #expect(SidebarRowID.row(for: "/Shared/Fotos/Viaje", current: clicked, favorites: favorites, places: places) == clicked)
        // Entering a subfolder keeps to the current tree.
        #expect(SidebarRowID.row(for: "/Shared/Fotos/Otra", current: fotosTree, favorites: favorites, places: places)
            == SidebarRowID(section: .favorites, root: "/Shared/Fotos", path: "/Shared/Fotos/Otra"))
        // Outside every favorite: the most specific place.
        #expect(SidebarRowID.row(for: "/Users/me/Library/CloudStorage/Dropbox/Fotos", current: nil, favorites: favorites, places: places)?.root
            == "/Users/me/Library/CloudStorage/Dropbox")
    }
}

extension BrowserTests {
    @Test func `copy into the Trash keeps the content and removes the original`() throws {
        let file = folder.appending(path: "b.jpg")
        try Data("photo".utf8).write(to: file)
        let trashed = try Browser.copyIntoTrashFolder(file)
        defer { try? FileManager.default.removeItem(at: trashed) }
        #expect(!exists("b.jpg"))
        #expect(try Data(contentsOf: trashed) == Data("photo".utf8))
    }
}

extension BrowserTests {
    @Test func `a file that cannot be trashed stays, with a notice and never an alert`() async throws {
        // A read-only folder: the file can be read (copied) but not moved or deleted.
        let locked = folder.appending(path: "sub")
        try Data("photo".utf8).write(to: locked.appending(path: "keep.jpg"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        browser.open(locked)
        browser.select(0)
        await browser.deleteSelected()
        #expect(browser.errorMessage == nil)
        #expect(browser.notice?.contains("keep.jpg") == true)
        #expect(names == ["keep.jpg"])
        #expect(FileManager.default.fileExists(atPath: locked.appending(path: "keep.jpg").path))
        #expect(!browser.canUndo)
    }
}

extension BrowserTests {
    private var sub: URL { folder.appending(path: "sub") }
    private func url(_ name: String) -> URL { browser.items.first { $0.name == name }!.url }
    private var subNames: [String] { (try? Browser.contents(of: sub).map(\.name)) ?? [] }

    @Test func `dropping a selected file moves the whole selection, one undo brings it all back`() async {
        browser.setSelection([url("a.jpg").path, url("b.jpg").path])
        let moves = browser.plannedMoves([url("b.jpg")], into: sub)
        #expect(moves.map(\.from.lastPathComponent) == ["a.jpg", "b.jpg"])

        await browser.transfer(moves)
        #expect(names == ["sub", "c.jpg"])
        #expect(subNames == ["a.jpg", "b.jpg"])

        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(subNames.isEmpty)
        #expect(selectedNames == ["a.jpg", "b.jpg"])
        #expect(!browser.canUndo)
    }

    // Undoing a copy sends the copies to the real Trash, so it is left out here.
    @Test func `a copy keeps the originals and never replaces a file with the same name`() async throws {
        try Data("keep".utf8).write(to: sub.appending(path: "b.jpg"))
        browser.setSelection([url("a.jpg").path, url("b.jpg").path])
        await browser.transfer(browser.plannedMoves([url("a.jpg")], into: sub), copying: true)
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(subNames == ["a.jpg", "b.jpg"])
        #expect(try Data(contentsOf: sub.appending(path: "b.jpg")) == Data("keep".utf8))
        #expect(browser.notice?.contains("no se ha copiado") == true)
        #expect(browser.canUndo)
    }

    @Test func `dropping an unselected file moves only that file`() async {
        browser.setSelection([url("a.jpg").path])
        await browser.transfer(browser.plannedMoves([url("c.jpg")], into: sub))
        #expect(names == ["sub", "a.jpg", "b.jpg"])
        #expect(subNames == ["c.jpg"])
    }

    @Test func `a move never replaces a file with the same name`() async throws {
        try Data("keep".utf8).write(to: sub.appending(path: "a.jpg"))
        browser.clearSelection()
        await browser.transfer(browser.plannedMoves([url("a.jpg"), url("b.jpg")], into: sub))
        #expect(names == ["sub", "a.jpg", "c.jpg"])
        #expect(subNames == ["a.jpg", "b.jpg"])
        #expect(try Data(contentsOf: sub.appending(path: "a.jpg")) == Data("keep".utf8))
        #expect(browser.notice?.contains("a.jpg") == true)
        #expect(browser.errorMessage == nil)
    }

    @Test func `a folder cannot go into itself or its subfolders, and a drop in place does nothing`() throws {
        let inner = sub.appending(path: "inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        #expect(browser.plannedMoves([url("sub")], into: sub).isEmpty)
        #expect(browser.plannedMoves([url("sub")], into: inner).isEmpty)
        #expect(browser.plannedMoves([url("a.jpg")], into: folder).isEmpty)
        // Not a file: a link dragged in from a browser.
        #expect(browser.plannedMoves([URL(string: "https://example.com/a.jpg")!], into: sub).isEmpty)
    }

    @Test func `moving a folder updates the sidebar tree, and undo restores it`() async throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "other"), withIntermediateDirectories: true)
        browser.open(folder)
        browser.setExpanded(folder, true)
        browser.setExpanded(sub, true)
        browser.clearSelection()
        await browser.transfer(browser.plannedMoves([url("other")], into: sub))
        await browser.finishLoading()
        #expect(browser.subfolders[folder.path]?.map(\.lastPathComponent) == ["sub"])
        #expect(browser.subfolders[sub.path]?.map(\.lastPathComponent) == ["other"])

        await browser.undo()
        await browser.finishLoading()
        #expect(browser.subfolders[folder.path]?.map(\.lastPathComponent) == ["other", "sub"])
        #expect(browser.subfolders[sub.path]?.isEmpty == true)
    }

    @Test func `reveal expands the tree from the top-level row down to the folder`() throws {
        let deep = sub.appending(path: "inner/deep")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        browser.reveal(deep.path, under: folder.path)
        #expect(browser.isExpanded(folder))
        #expect(browser.isExpanded(sub))
        #expect(browser.isExpanded(sub.appending(path: "inner")))
        #expect(!browser.isExpanded(deep))
    }
}

extension BrowserTests {
    @Test func `the sidebar tree lists expanded folders depth first with their guide lines and the path to the selection`() {
        // R
        // ├ A
        // │ ├ A1
        // │ └ A2   <- selected
        // └ B
        let r = URL(filePath: "/R")
        let a = URL(filePath: "/R/A"), b = URL(filePath: "/R/B")
        let a1 = URL(filePath: "/R/A/A1"), a2 = URL(filePath: "/R/A/A2")
        let selected = SidebarRowID(section: .favorites, root: "/R", path: a2.path)
        let rows = SidebarRow.tree(
            [r, URL(filePath: "/S")], section: .favorites,
            expanded: ["/R", "/R/A"], subfolders: ["/R": [a, b], "/R/A": [a1, a2]], selected: selected
        )
        #expect(rows.map(\.id.path) == ["/R", "/R/A", "/R/A/A1", "/R/A/A2", "/R/B", "/S"])
        #expect(rows.map(\.depth) == [0, 1, 2, 2, 1, 0])
        #expect(rows.map(\.hasNextSibling) == [false, true, true, false, false, false])
        // A1 and A2 draw a line through for A's branch, which goes on to B.
        #expect(rows[2].continues == [true])
        #expect(rows.map(\.isOnPath) == [true, true, false, false, false, false])
        #expect(rows[1].trail == [.arrival])            // R -> A
        #expect(rows[2].trail == [.none, .through])     // A's line passes A1 on its way to A2
        #expect(rows[3].trail == [.none, .arrival])     // ... and ends at A2
        #expect(rows[4].trail == [.none])               // B: past the selection
        #expect(SidebarRow.rootIndex(at: 5, in: rows) == 1)
        #expect(SidebarRow.rootIndex(at: 6, in: rows) == 2)
    }
}

extension BrowserTests {
    @Test func `the breadcrumb starts at the startup disk, a cloud folder or an external disk`() {
        func crumbs(_ path: String) -> [String] { Locations.breadcrumb(for: URL(filePath: path)).map(\.path) }
        #expect(crumbs("/Users/me/Fotos") == ["/", "/Users", "/Users/me", "/Users/me/Fotos"])
        #expect(crumbs("/") == ["/"])
        #expect(crumbs("/Users/me/Library/CloudStorage/GoogleDrive-me@example.com/Mi unidad")
            == ["/Users/me/Library/CloudStorage/GoogleDrive-me@example.com", "/Users/me/Library/CloudStorage/GoogleDrive-me@example.com/Mi unidad"])
        #expect(crumbs("/Users/me/Library/Mobile Documents/com~apple~CloudDocs/Notas")
            == ["/Users/me/Library/Mobile Documents/com~apple~CloudDocs", "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/Notas"])
        #expect(crumbs("/Volumes/Disco/Fotos") == ["/Volumes/Disco", "/Volumes/Disco/Fotos"])
    }

    @Test func `opening a folder higher up selects the subfolder that leads back down`() async throws {
        let deep = sub.appending(path: "inner/deep")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        browser.open(deep)
        browser.openAncestor(folder)
        await browser.finishLoading()
        #expect(browser.folder?.lastPathComponent == folder.lastPathComponent)
        #expect(selectedName == "sub")
    }
}

extension BrowserTests {
    @Test func `a new folder gets a free default name, is selected, and undo removes it`() async throws {
        browser.promptNewFolder()
        #expect(browser.newFolderName == "carpeta sin título")
        browser.createFolder(named: try #require(browser.newFolderName))
        #expect(names == ["carpeta sin título", "sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(selectedName == "carpeta sin título")

        browser.promptNewFolder()
        #expect(browser.newFolderName == "carpeta sin título 2")

        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(!browser.canUndo)
    }

    @Test func `a new folder never replaces anything and refuses names it could not show`() {
        browser.createFolder(named: "a.jpg")
        #expect(browser.notice?.contains("a.jpg") == true)
        browser.createFolder(named: "  ")
        browser.createFolder(named: "x/y")
        browser.createFolder(named: ".oculta")
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(!exists(".oculta"))
        #expect(!browser.canUndo)
    }

    @Test func `undoing a new folder that is no longer empty never deletes what is in it`() async throws {
        browser.createFolder(named: "nueva")
        let nueva = folder.appending(path: "nueva")
        try Data("keep".utf8).write(to: nueva.appending(path: "keep.txt"))
        // A locked parent: the folder can be neither removed nor moved to the Trash.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        await browser.undo()
        #expect(try Data(contentsOf: nueva.appending(path: "keep.txt")) == Data("keep".utf8))
        #expect(browser.notice?.contains("nueva") == true)
    }

    @Test func `a folder that cannot be moved keeps all its content`() async throws {
        let locked = folder.appending(path: "locked")
        let inside = locked.appending(path: "album")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: inside.appending(path: "keep.jpg"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        await browser.transfer([FileMove(from: inside, to: sub.appending(path: "album"))])
        #expect(try Data(contentsOf: inside.appending(path: "keep.jpg")) == Data("keep".utf8))
        #expect(!FileManager.default.fileExists(atPath: sub.appending(path: "album").path))
        #expect(browser.notice?.contains("album") == true)
    }
}

extension BrowserTests {
    /// Waits for the watcher, up to 5 seconds.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test func `a selection that includes the destination folder still moves the rest`() {
        browser.selectAll()
        #expect(browser.plannedMoves([url("a.jpg")], into: sub).map(\.from.lastPathComponent) == ["a.jpg", "b.jpg", "c.jpg"])
    }

    @Test func `a menu acts on the whole selection only when opened on one of its items`() {
        browser.setSelection([url("a.jpg").path, url("b.jpg").path])
        #expect(browser.targets(of: browser.items[1]).map(\.name) == ["a.jpg", "b.jpg"])
        #expect(browser.targets(of: browser.items[3]).map(\.name) == ["c.jpg"])
    }

    @Test func `deleting an unselected folder from the menu keeps the selection, and undo restores its content`() async throws {
        try Data("keep".utf8).write(to: sub.appending(path: "keep.txt"))
        browser.select(2) // b.jpg
        await browser.delete([browser.items[0]])
        #expect(names == ["a.jpg", "b.jpg", "c.jpg"])
        #expect(selectedName == "b.jpg")
        #expect(!exists("sub"))

        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(browser.items[0].isFolder)
        #expect(subNames == ["keep.txt"])
    }

    @Test func `renaming keeps the extension, never replaces anything, and undo reverts it`() async throws {
        let item = browser.items[1]
        browser.promptRename(item)
        #expect(browser.newName == "a")
        await browser.rename(item, to: "b")
        #expect(browser.notice?.contains("b.jpg") == true)
        await browser.rename(item, to: "x/y")
        await browser.rename(item, to: ".oculto")
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
        #expect(!browser.canUndo)

        await browser.rename(item, to: "A") // only the case changes
        #expect(names == ["sub", "A.jpg", "b.jpg", "c.jpg"])
        await browser.rename(browser.items[1], to: "z")
        #expect(names == ["sub", "b.jpg", "c.jpg", "z.jpg"])
        #expect(selectedName == "z.jpg")
        await browser.undo()
        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
    }

    @Test func `a favorite follows its folder when it is renamed, and back on undo`() async {
        browser.favorites.add(browser.items[0].url)
        await browser.rename(browser.items[0], to: "viaje")
        #expect(browser.favorites.urls.last?.lastPathComponent == "viaje")
        await browser.undo()
        #expect(browser.favorites.urls.last?.lastPathComponent == "sub")
    }

    @Test(arguments: [("photo.png", UTType.png), ("photo.jpg", .jpeg), ("photo.heic", .heic), ("photo.tiff", .tiff)])
    func `rotating turns what is shown, four turns are a full circle, and undo restores the file`(name: String, type: UTType) async throws {
        let file = try writeImage(name, width: 40, height: 20, type: type)
        let created = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: file.path)
        let original = try Data(contentsOf: file)
        browser.open(folder)
        let item = try #require(browser.items.first { $0.name == name })

        await browser.rotate([item], clockwise: true)
        // Red was on the left: a turn to the right puts it on top.
        #expect(try topIsRed(file))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.creationDate] as? Date == created)
        await browser.rotate([item], clockwise: false)
        await browser.rotate([item], clockwise: false)
        #expect(try !topIsRed(file))
        for _ in 0..<3 { await browser.undo() }
        #expect(try Data(contentsOf: file) == original)
        #expect(!browser.canUndo)
    }

    /// Whether the image as shown is 20x40 with red on top.
    private func topIsRed(_ url: URL) throws -> Bool {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 40,
        ] as CFDictionary
        let image = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, options))
        #expect(image.width == 20 && image.height == 40)
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -10, y: -30, width: 20, height: 40)) // a quarter from the top
        return pixel[0] > 200 && pixel[2] < 60
    }

    @Test func `changes made in other apps show in the grid, the tree and the favorites by themselves`() async throws {
        let fileManager = FileManager.default
        browser.favorites.add(sub)
        browser.setExpanded(folder, true)
        await browser.finishLoading()
        browser.watch(browser.watchedFolders)
        defer { browser.watch([]) }
        try await Task.sleep(for: .milliseconds(500)) // the stream starts in the background

        let away = fileManager.temporaryDirectory.appending(path: "GrosViewTests-\(UUID().uuidString)")
        try fileManager.moveItem(at: sub, to: away)
        try fileManager.removeItem(at: folder.appending(path: "a.jpg"))
        #expect(await eventually { names == ["b.jpg", "c.jpg"] })
        #expect(await eventually { browser.subfolders[folder.path]?.isEmpty == true })
        #expect(await eventually { !browser.visibleFavorites.contains { $0.lastPathComponent == "sub" } })
        #expect(browser.favorites.contains(sub), "the shortcut stays saved")

        try fileManager.moveItem(at: away, to: sub)
        #expect(await eventually { names == ["sub", "b.jpg", "c.jpg"] })
        #expect(await eventually { browser.visibleFavorites.contains { $0.lastPathComponent == "sub" } })
    }

    @Test func `when the folder shown is deleted elsewhere, the closest one above shows`() async throws {
        let deep = sub.appending(path: "inner/deep")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        browser.open(deep)
        try FileManager.default.removeItem(at: sub)
        await browser.refreshInBackground()
        await browser.finishLoading()
        #expect(browser.folder?.lastPathComponent == folder.lastPathComponent)
    }

    @Test func `a refresh during deletions never brings back files on their way to the Trash`() async {
        browser.setSelection([url("a.jpg").path, url("b.jpg").path])
        let refresh = Task { await browser.refreshInBackground() }
        let delete = Task { await browser.deleteSelected() }
        await refresh.value
        #expect(names == ["sub", "c.jpg"])
        await delete.value
        await browser.undo()
        #expect(names == ["sub", "a.jpg", "b.jpg", "c.jpg"])
    }
}

extension BrowserTests {
    @Test func `the home folder and its standard folders are never copied and emptied`() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(Browser.isSystemFolder(home))
        #expect(Browser.isSystemFolder(home.appending(path: "Movies", directoryHint: .isDirectory)))
        #expect(!Browser.isSystemFolder(home.appending(path: "Movies/Viaje")))
        #expect(!Browser.isSystemFolder(folder))
    }

    @Test func `copying a folder into the Trash keeps its content and leaves nothing behind`() throws {
        try Data("keep".utf8).write(to: sub.appending(path: "keep.txt"))
        let trashed = try Browser.copyIntoTrashFolder(sub)
        defer { try? FileManager.default.removeItem(at: trashed) }
        #expect(try Data(contentsOf: trashed.appending(path: "keep.txt")) == Data("keep".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["a.jpg", "b.jpg", "c.jpg"])
    }
}

extension BrowserTests {
    @Test func `a move shows its progress from the drop to the end, counts what failed, and goes away`() async throws {
        try Data("keep".utf8).write(to: sub.appending(path: "a.jpg"))
        browser.setSelection([url("a.jpg").path, url("b.jpg").path])
        let first = Task { await browser.transfer(browser.plannedMoves([url("a.jpg")], into: sub)) }
        let second = Task { await browser.transfer([FileMove(from: folder.appending(path: "c.jpg"), to: sub.appending(path: "c.jpg"))]) }
        #expect(await eventually { browser.transferProgress != nil })
        #expect(browser.transferProgress?.place == "sub")
        await first.value
        await second.value
        let end = try #require(browser.transferProgress)
        #expect(end.isFinished && end.fraction == 1)
        #expect(end.total == 3, "a drop made meanwhile joins the count")
        #expect(end.succeeded == 2, "a.jpg was taken")
        #expect(await eventually { browser.transferProgress == nil })
    }
}

extension BrowserTests {
    @Test func `only files in cloud folders are dragged as a copy, with their name and content`() throws {
        let cloud = URL(filePath: "/Users/me/Library/CloudStorage/Dropbox/Fotos/a.jpg")
        #expect(DragCopies.needsCopy(FileItem(url: cloud, isFolder: false)))
        #expect(!DragCopies.needsCopy(FileItem(url: cloud, isFolder: true)))
        #expect(!DragCopies.needsCopy(FileItem(url: URL(filePath: "/Users/me/Desktop/a.jpg"), isFolder: false)))

        let file = folder.appending(path: "a.jpg")
        try Data("photo".utf8).write(to: file)
        let copy = try DragCopies.make(file)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        #expect(copy.lastPathComponent == "a.jpg")
        #expect(try Data(contentsOf: copy) == Data("photo".utf8))
    }

    @Test func `a move by another app trashes only the originals whose copy it took`() async throws {
        let taken = try DragCopies.make(url("a.jpg")), left = try DragCopies.make(url("b.jpg"))
        defer { for copy in [taken, left] { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) } }
        try FileManager.default.removeItem(at: taken)
        let finish = Task { await browser.finishMove([(browser.items[1], taken), (browser.items[2], left)]) }
        #expect(await eventually { names == ["sub", "b.jpg", "c.jpg"] })
        try? await Task.sleep(for: .milliseconds(700))
        #expect(exists("b.jpg") && !exists("a.jpg"))
        await browser.undo()
        #expect(exists("a.jpg"))
        finish.cancel()
    }
}
