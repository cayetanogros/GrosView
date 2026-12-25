import Foundation
import Observation
import SwiftUI // Array.move(fromOffsets:toOffset:)

/// Sidebar favorites: an ordered list of folder shortcuts, saved in UserDefaults.
/// Editing favorites never touches the folders on disk.
@Observable
final class Favorites {
    private static let key = "favorites"
    private let defaults: UserDefaults
    private(set) var urls: [URL]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        urls = defaults.stringArray(forKey: Self.key)?.map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? Self.defaultFolders
    }

    static var defaultFolders: [URL] {
        let fileManager = FileManager.default
        let folders: [FileManager.SearchPathDirectory] = [
            .desktopDirectory, .documentDirectory, .downloadsDirectory, .picturesDirectory, .moviesDirectory,
        ]
        return [fileManager.homeDirectoryForCurrentUser]
            + folders.compactMap { fileManager.urls(for: $0, in: .userDomainMask).first }
    }

    func contains(_ url: URL) -> Bool {
        index(of: url) != nil
    }

    /// Adds a folder at `index` (end by default). Files, packages and existing favorites are ignored.
    func add(_ url: URL, at index: Int? = nil) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard values?.isDirectory == true, values?.isPackage != true, !contains(url) else { return }
        urls.insert(url, at: min(index ?? urls.count, urls.count))
        save()
    }

    /// Removes the shortcut and returns where it was, so it can be undone.
    @discardableResult
    func remove(_ url: URL) -> Int? {
        guard let index = index(of: url) else { return nil }
        urls.remove(at: index)
        save()
        return index
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        urls.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Points favorites at folders moved or renamed in the app, and at what is inside them.
    func follow(_ moves: [FileMove]) {
        let updated = urls.map { url in
            for move in moves where url.path == move.from.path || url.path.hasPrefix(move.from.path + "/") {
                return URL(filePath: move.to.path + url.path.dropFirst(move.from.path.count), directoryHint: .isDirectory)
            }
            return url
        }
        guard updated != urls else { return }
        urls = updated
        save()
    }

    private func index(of url: URL) -> Int? {
        urls.firstIndex { $0.path == url.path }
    }

    private func save() {
        defaults.set(urls.map(\.path), forKey: Self.key)
    }
}
