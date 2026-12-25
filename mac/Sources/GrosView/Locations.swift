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
        #if DEMO
        cloud() + volumes().filter { $0.path == "/" }
        #else
        cloud() + volumes()
        #endif
    }

    /// Finder-style name. Cloud folders are named "<Provider>-<account>" on disk,
    /// e.g. "GoogleDrive-name@example.com": show the provider only.
    static func name(for url: URL) -> String {
        if isCloudStorage(url) {
            let provider = String(url.lastPathComponent.prefix { $0 != "-" })
            return providerNames[provider] ?? provider
        }
        // Worked out from the path alone, never by asking the file system: the sidebar asks for
        // names on the main thread while drawing, and a folder whose File Provider or privacy
        // check hangs (e.g. Desktop and Documents in iCloud) would freeze the whole window.
        if let known = knownNames[url.standardizedFileURL.path] { return known }
        return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }

    /// Finder names of the home folders (in the app's language), the home folder and the startup disk.
    private static let knownNames: [String: String] = {
        let fileManager = FileManager.default
        let folders: [(FileManager.SearchPathDirectory, String)] = [
            (.desktopDirectory, String(localized: "Escritorio")),
            (.documentDirectory, String(localized: "Documentos")),
            (.downloadsDirectory, String(localized: "Descargas")),
            (.picturesDirectory, String(localized: "Imágenes")),
            (.moviesDirectory, String(localized: "Vídeos")),
            (.musicDirectory, String(localized: "Música")),
            (.applicationDirectory, String(localized: "Aplicaciones")),
        ]
        var names = [
            fileManager.homeDirectoryForCurrentUser.standardizedFileURL.path: NSUserName(),
            "/": "Macintosh HD",
            "/Applications": String(localized: "Aplicaciones"),
        ]
        for (directory, name) in folders {
            if let url = fileManager.urls(for: directory, in: .userDomainMask).first {
                names[url.standardizedFileURL.path] = name
            }
        }
        let iCloudDrive = fileManager.homeDirectoryForCurrentUser.appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
        names[iCloudDrive.standardizedFileURL.path] = "iCloud Drive"
        return names
    }()

    /// The folders from the top of the folder's place down to the folder itself. Cloud storage and
    /// external disks start at their own top; everything else at the startup disk.
    static func breadcrumb(for folder: URL) -> [URL] {
        let components = folder.pathComponents // ["/", "Users", ...]
        var start = 0
        for index in components.indices.dropLast(2) {
            let pair = (components[index], components[index + 1])
            if pair == ("Library", "CloudStorage") || pair == ("Library", "Mobile Documents") && components[index + 2] == "com~apple~CloudDocs" {
                start = index + 2
            }
        }
        if start == 0, components.count > 2, components[1] == "Volumes" { start = 2 }
        return (start..<components.count).map { end in
            end == 0 ? URL(filePath: "/") : URL(filePath: "/" + components[1...end].joined(separator: "/"), directoryHint: .isDirectory)
        }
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
