import CoreServices
import Foundation

/// Reports folders whose content changed on disk, whoever changed it (Finder, other apps).
/// All its state lives on `queue`: resolving a path can block on cloud or network folders.
nonisolated final class FolderWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.grosview.GrosView.watcher")
    private let onChange: @Sendable (Set<String>) -> Void
    private var stream: FSEventStreamRef?
    private var roots: Set<String> = []
    /// Watched folders by real path, which is how events name them (/var is /private/var).
    private var folders: [String: Set<String>] = [:]

    init(onChange: @escaping @Sendable (Set<String>) -> Void) {
        self.onChange = onChange
    }

    /// Replaces the watched folders. The running stream keeps the watcher alive: an empty set stops it.
    func watch(_ paths: Set<String>) {
        queue.async { self.update(paths) }
    }

    private func update(_ paths: Set<String>) {
        folders = Dictionary(grouping: paths, by: Self.realPath).mapValues(Set.init)
        let newRoots = Self.roots(of: folders.keys)
        guard newRoots != roots else { return }
        roots = newRoots
        let old = stream
        // The new stream starts before the old one stops, so no change falls in between.
        stream = newRoots.isEmpty ? nil : start(newRoots)
        if let old {
            FSEventStreamStop(old)
            FSEventStreamInvalidate(old)
            FSEventStreamRelease(old)
        }
    }

    private func start(_ roots: Set<String>) -> FSEventStreamRef? {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<FolderWatcher>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                if let info { Unmanaged<FolderWatcher>.fromOpaque(info).release() }
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            watcher.handle(Array(zip(paths, UnsafeBufferPointer(start: flags, count: count))))
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, Array(roots) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)
        ) else { return nil }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        return stream
    }

    private func handle(_ events: [(path: String, flags: FSEventStreamEventFlags)]) {
        var changed: Set<String> = []
        for event in events {
            let path = event.path.count > 1 && event.path.hasSuffix("/") ? String(event.path.dropLast()) : event.path
            if event.flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                // Too many changes to list: anything below may have changed.
                for (real, watched) in folders where Self.contains(path, real) { changed.formUnion(watched) }
            } else if let watched = folders[path] {
                changed.formUnion(watched)
            }
        }
        if !changed.isEmpty { onChange(changed) }
    }

    /// Streams cover whole subtrees, so only the topmost folders are needed. External disks
    /// always get their own.
    private static func roots(of paths: some Collection<String>) -> Set<String> {
        var roots: Set<String> = []
        for path in paths.sorted() where !roots.contains(where: { contains($0, path) && volume($0) == volume(path) }) {
            roots.insert(path)
        }
        return roots
    }

    private static func volume(_ path: String) -> String? {
        let components = path.split(separator: "/")
        return components.count > 1 && components[0] == "Volumes" ? String(components[1]) : nil
    }

    private static func contains(_ folder: String, _ path: String) -> Bool {
        folder == "/" || path == folder || path.hasPrefix(folder + "/")
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
