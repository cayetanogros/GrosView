import AppKit

/// Well-known places: cloud storage, volumes, and how to name and draw them.
enum Locations {
    /// iCloud Drive plus every File Provider folder (Dropbox, Google Drive, OneDrive...).
    nonisolated static func cloud() -> [URL] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        var urls: [URL] = []
        let iCloudDrive = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
        if fileManager.fileExists(atPath: iCloudDrive.path) { urls.append(iCloudDrive) }
        urls += (try? fileManager.contentsOfDirectory(
            at: home.appending(path: "Library/CloudStorage"),
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )) ?? []
        return urls
    }

    nonisolated static func volumes() -> [URL] {
        FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
    }

    /// Cloud storage first, then disks, like Finder. Off the main thread: listing cloud
    /// folders and network disks can block.
    @concurrent
    static func places() async -> [URL] {
        cloud() + volumes()
    }

    /// Finder-style name. Cloud folders are named "<Provider>-<account>" on disk,
    /// e.g. "GoogleDrive-name@example.com": show the provider only.
    static func name(for url: URL) -> String {
        if isCloudStorage(url) {
            let provider = String(url.lastPathComponent.prefix { $0 != "-" })
            return providerNames[provider] ?? provider
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    static func symbol(for url: URL) -> String {
        if url.path == "/" { return "internaldrive" }
        if url.deletingLastPathComponent().path == "/Volumes" { return "externaldrive" }
        if isCloudStorage(url) { return "cloud" }
        if url.path.hasSuffix("/Library/Mobile Documents/com~apple~CloudDocs") { return "icloud" }
        return symbols[url.path] ?? "folder"
    }

    private static func isCloudStorage(_ url: URL) -> Bool {
        url.deletingLastPathComponent().path.hasSuffix("/Library/CloudStorage")
    }

    private static let providerNames = ["GoogleDrive": "Google Drive", "OneDrive": "OneDrive", "Box": "Box"]

    private static let symbols: [String: String] = {
        let fileManager = FileManager.default
        let folders: [(FileManager.SearchPathDirectory, String)] = [
            (.desktopDirectory, "menubar.dock.rectangle"),
            (.documentDirectory, "doc"),
            (.downloadsDirectory, "arrow.down.circle"),
            (.picturesDirectory, "photo"),
            (.moviesDirectory, "film"),
        ]
        var symbols = [fileManager.homeDirectoryForCurrentUser.path: "house"]
        for (directory, symbol) in folders {
            if let url = fileManager.urls(for: directory, in: .userDomainMask).first { symbols[url.path] = symbol }
        }
        return symbols
    }()
}
