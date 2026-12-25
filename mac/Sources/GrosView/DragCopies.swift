import Foundation

/// Temporary copies of cloud files, handed to other apps in place of the originals. macOS can
/// stop the app from sharing files of a cloud folder (Dropbox) even though it can read them, and
/// then the drag reaches the other app empty. The disk shares the content, so a copy takes no room.
enum DragCopies {
    private static var copies: [String: URL] = [:]
    nonisolated private static let folder = FileManager.default.temporaryDirectory.appending(path: "GrosView-drag")
    /// Selecting more than this does not download them all just in case.
    private static let maximumDownloads = 50

    static func needsCopy(_ item: FileItem) -> Bool {
        !item.isFolder && item.url.deletingLastPathComponent().resolvingSymlinksInPath().path.contains("/Library/CloudStorage/")
    }

    /// The copy to drag, made now if the content is on this Mac (instant). Nil while it is only in
    /// the cloud: downloading it here would freeze the app.
    static func ready(_ item: FileItem) -> URL? {
        if let copy = existing(item) { return copy }
        guard !isOnlyInCloud(item.url), let copy = try? make(item.url) else { return nil }
        copies[key(item)] = copy
        return copy
    }

    /// Downloads and copies the ones that are only in the cloud, so they can be dragged out.
    static func prepare(_ items: [FileItem]) async {
        let pending = items.filter { needsCopy($0) && existing($0) == nil && isOnlyInCloud($0.url) }
        guard pending.count <= maximumDownloads else { return }
        for item in pending {
            if Task.isCancelled { return }
            if let copy = try? await download(item.url) { copies[key(item)] = copy }
        }
    }

    /// Leftovers of earlier sessions. Not removed sooner: the other app may read a file long after the drop.
    @concurrent
    static func removeOld() async {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func existing(_ item: FileItem) -> URL? {
        copies[key(item)].flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// An edited file gets a new copy.
    private static func key(_ item: FileItem) -> String {
        "\(item.url.path)#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)"
    }

    @concurrent
    private static func download(_ url: URL) async throws -> URL { try make(url) }

    /// Each in its own folder, to keep the file's name.
    nonisolated static func make(_ url: URL) throws -> URL {
        let own = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let copy = own.appending(path: url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private static func isOnlyInCloud(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }
}
