import AppKit

/// Drags files out of the grid with an AppKit session. SwiftUI's `.draggable` carries a single
/// item and only lets other apps copy it; this one carries every item and lets Finder move them.
final class FileDrag: NSObject, NSDraggingSource {
    /// What the running drag carries; empty when none started here.
    private(set) static var urls: [URL] = []
    /// AppKit does not promise to keep the source alive.
    private static var current: FileDrag?

    /// Set by the app's own drop targets: they work with the originals.
    static var droppedInside = false

    /// How a drag to another app went.
    struct Outcome {
        /// Originals dragged as a copy, with that copy (see `DragCopies`).
        var copies: [(original: FileItem, copy: URL)] = []
        /// Files still only in the cloud, which other apps may not have received.
        var notDownloaded: [FileItem] = []
        /// The other app moved what it was given.
        var moved = false
    }

    private var outcome: Outcome
    private let onEnd: (Outcome) -> Void

    private init(outcome: Outcome, onEnd: @escaping (Outcome) -> Void) {
        self.outcome = outcome
        self.onEnd = onEnd
    }

    /// Starts dragging `items` from the mouse event being handled. `onEnd` runs after the drop.
    static func begin(_ items: [FileItem], onEnd: @escaping (Outcome) -> Void) {
        guard current == nil, !items.isEmpty,
              let event = NSApp.currentEvent, event.type == .leftMouseDragged,
              let view = event.window?.contentView
        else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let side: CGFloat = 64
        var outcome = Outcome()
        let draggingItems = items.map { item in
            var shared = item.url
            if DragCopies.needsCopy(item) {
                if let copy = DragCopies.ready(item) {
                    shared = copy
                    outcome.copies.append((item, copy))
                } else {
                    outcome.notDownloaded.append(item)
                }
            }
            let draggingItem = NSDraggingItem(pasteboardWriter: shared as NSURL)
            let image = Thumbnails.largestCached(item)
                ?? NSWorkspace.shared.icon(for: item.isFolder ? .folder : item.type)
            let scale = side / max(image.size.width, image.size.height, 1)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            draggingItem.setDraggingFrame(
                CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                contents: image
            )
            return draggingItem
        }
        let source = FileDrag(outcome: outcome, onEnd: onEnd)
        droppedInside = false
        current = source
        urls = items.map(\.url)
        let session = view.beginDraggingSession(with: draggingItems, event: event, source: source)
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Finder picks as it does with its own files: move, or copy with Option or to another disk.
        [.move, .copy, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Self.current = nil
        Self.urls = []
        if Self.droppedInside { outcome = Outcome() }
        outcome.moved = operation.contains(.move)
        onEnd(outcome)
    }
}
