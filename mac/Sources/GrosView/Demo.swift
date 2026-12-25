#if DEMO
import AppKit
import AVFoundation
import ScreenCaptureKit

/// Demo build only (`./build-demo.sh`, compiled with `-DDEMO`): plays a scripted tour of the
/// app on sample photos and records the app's own windows, for the presentation video.
/// None of this is in the shipping app.
enum Demo {
    /// Working copy the tour edits; rebuilt from `source` on every run.
    /// The tour is recorded once per language: `--args -AppleLanguages "(en)" -AppleLocale en_US`.
    nonisolated static let english = Bundle.main.preferredLocalizations.first == "en"
    static let root = URL(filePath: english ? "/Users/Shared/Photos" : "/Users/Shared/Fotos")
    static let source = URL(filePath: "/Users/Shared/GrosView Demo Source 2").appending(path: english ? "en" : "es")
    nonisolated static let output = URL(filePath: "/Users/Shared/GrosView Demo Output").appending(path: english ? "en" : "es")
    /// Deleted files go here instead of the person's Trash; the app looks and behaves the same.
    nonisolated static let trashFolder = output.appending(path: "Papelera")
    /// Only a folder carrying this marker is ever deleted by the demo.
    private static let marker = ".grosview-demo"

    static func start(_ browser: Browser) {
        UserDefaults.standard.set(true, forKey: "permissionsReviewed")
        UserDefaults.standard.set(true, forKey: ViewOption.lockGrid)
        UserDefaults.standard.set(false, forKey: ViewOption.tiles)
        UserDefaults.standard.set(110.0, forKey: ViewOption.thumbnailSize)
        UserDefaults.standard.set(ViewMode.thumbnails.rawValue, forKey: ViewOption.mode)
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if #available(macOS 15.0, *) {
                await DemoDirector(browser: browser).run()
            }
        }
    }

    /// Fresh copy of the sample folders, and an empty output folder.
    static func prepare() throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: root.path) {
            guard fileManager.fileExists(atPath: root.appending(path: marker).path) else {
                throw DemoError("\(root.path) existe y no es de la demo: no se toca.")
            }
            try fileManager.removeItem(at: root)
        }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appending(path: marker))
        for folder in try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            try fileManager.copyItem(at: folder, to: root.appending(path: folder.lastPathComponent))
        }
        try? fileManager.removeItem(at: output)
        try fileManager.createDirectory(at: trashFolder, withIntermediateDirectories: true)
    }
}

/// A rubber band drawn by the tour: from the cell at `from` towards the cell at `to`.
struct DemoMarquee: Equatable {
    var from: Int
    var to: Int
    var progress: Double
}

struct DemoError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@available(macOS 15.0, *)
final class DemoDirector {
    private let browser: Browser
    private let recorder = DemoRecorder()
    private var start = ContinuousClock.now
    private var marks: [[String: Any]] = []
    private var menu: NSMenu?
    private var menuItem: NSMenuItem?

    init(browser: Browser) {
        self.browser = browser
    }

    func run() async {
        do {
            try Demo.prepare()
            setUpSidebar()
            arrangeWindow()
            // An inactive window is drawn dimmed: wait for the focus.
            for _ in 0..<20 where !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard NSApp.isActive else { throw DemoError("La ventana no se activó.") }
            try? await Task.sleep(for: .seconds(1))
            let movie = Demo.output.appending(path: "demo.mov")
            try await recorder.start(to: movie)
            start = .now
            await tour()
            try await recorder.stop()
            try await recorder.waitForFile(movie)
            let log = try JSONSerialization.data(withJSONObject: marks, options: [.prettyPrinted])
            try log.write(to: Demo.output.appending(path: "demo-marks.json"))
        } catch {
            try? "\(error)\nscreen recording allowed: \(CGPreflightScreenCaptureAccess())".write(to: Demo.output.appending(path: "error.txt"), atomically: true, encoding: .utf8)
            let alert = NSAlert()
            alert.messageText = "No se pudo grabar la demo"
            alert.informativeText = """
                \(error.localizedDescription)

                Si falta permiso: Ajustes > Privacidad y seguridad > Grabación de pantalla, \
                activa GrosView Demo y vuelve a abrirla.
                """
            alert.runModal()
        }
        NSApp.terminate(nil)
    }

    // MARK: Set-up

    private func setUpSidebar() {
        for url in browser.favorites.urls { browser.favorites.remove(url) }
        browser.favorites.add(Demo.root)
        browser.setExpanded(Demo.root, true)
        browser.open(Demo.root.appending(path: Demo.english ? "Client project" : "Proyecto cliente"))
    }

    /// The main window fills the screen below the menu bar, so every take frames the same.
    private func arrangeWindow() {
        guard let screen = NSScreen.main,
              let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
        else { return }
        window.setFrame(screen.visibleFrame, display: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: The tour

    private var trip: URL { Demo.root.appending(path: Demo.english ? "Summer trip" : "Viaje de verano") }
    private var best: URL { Demo.root.appending(path: Demo.english ? "The best ones" : "Las mejores") }

    private func tour() async {
        // 1. Folders: star the trip folder in the sidebar, then open it from Favorites.
        mark("start")
        await pause(1.2)
        browser.demoHoverRow = SidebarRowID(section: .favorites, root: Demo.root.path, path: trip.path)
        mark("hover")
        await pause(1.0)
        browser.favorites.add(trip)
        mark("star")
        await pause(0.9)
        browser.demoHoverRow = nil
        await pause(0.4)
        browser.open(trip)
        mark("open")
        await pause(3.5)

        // 2. The grid: thumbnail size, then tiles.
        mark("zoom")
        await animate(1.6) { self.setThumbnailSize(110 + 110 * $0) }
        await pause(0.6)
        UserDefaults.standard.set(true, forKey: ViewOption.tiles)
        mark("tiles")
        await pause(1.0)
        await animate(1.0) { self.setThumbnailSize(220 - 60 * $0) }
        mark("grid")
        await pause(1.2)

        // 3. Full screen: a photo, the next one, a video.
        browser.select(0)
        mark("select")
        await pause(0.8)
        browser.toggleViewer()
        mark("space")
        await pause(1.8)
        browser.move(.right)
        mark("next-1")
        await pause(1.8)
        browser.move(.right)
        mark("next-2")
        await pause(3.5)
        browser.toggleViewer()
        mark("space-close")
        await pause(1.2)

        // 4. Culling: three deletes, one undo.
        browser.select(15)
        mark("cull")
        await pause(0.8)
        for number in 1...3 {
            await browser.deleteSelected()
            mark("delete-\(number)")
            await pause(0.6)
        }
        await pause(0.4)
        await browser.undo()
        mark("undo")
        await pause(1.4)

        // 5. The item menu on the photo that came out sideways, and Rotate Right.
        browser.select(5)
        await pause(0.8)
        await showMenu(at: 5, choosing: Demo.english ? "Rotate Right" : "Girar a la derecha")
        await pause(2.0)

        // 6. Crop: double-click, C, drag the frame in, apply.
        browser.select(0)
        await pause(0.6)
        browser.openItem(at: 0)
        mark("crop-open")
        await pause(1.1)
        let target = CGRect(x: 0.3, y: 0.2, width: 0.62, height: 0.74)
        mark("crop-frame")
        await animate(1.1) { t in
            self.browser.cropRect = CGRect(
                x: target.minX * t,
                y: target.minY * t,
                width: 1 - (1 - target.width) * t,
                height: 1 - (1 - target.height) * t
            )
        }
        await pause(0.7)
        await browser.applyCrop()
        mark("crop-apply")
        await pause(1.6)
        browser.closeViewer()
        mark("crop-close")
        await pause(1.4)

        // 7. Rubber band over two rows, then everything to a folder of the sidebar.
        browser.clearSelection()
        await pause(0.6)
        let last = browser.columns * 2 - 1
        mark("band")
        await animate(1.4) { self.browser.demoMarquee = DemoMarquee(from: 0, to: last, progress: $0) }
        browser.demoMarquee = nil
        mark("band-end")
        await pause(1.6)
        browser.demoDropTarget = best
        mark("drop-over")
        await pause(0.7)
        browser.demoDropTarget = nil
        let moves = browser.plannedMoves([browser.items[0].url], into: best)
        mark("drop")
        await browser.transfer(moves)
        mark("moved")
        await pause(2.4)
        browser.open(best)
        mark("best")
        await pause(2.0)
        browser.open(trip)
        await pause(1.5)

        // 8. The other views, and a folder made outside the app.
        UserDefaults.standard.set(120.0, forKey: ViewOption.thumbnailSize)
        UserDefaults.standard.set(ViewMode.details.rawValue, forKey: ViewOption.mode)
        mark("details")
        await pause(1.8)
        UserDefaults.standard.set(ViewMode.list.rawValue, forKey: ViewOption.mode)
        mark("list")
        await pause(1.8)
        UserDefaults.standard.set(ViewMode.thumbnails.rawValue, forKey: ViewOption.mode)
        mark("finder")
        await pause(1.0)
        try? FileManager.default.createDirectory(
            at: Demo.root.appending(path: Demo.english ? "Made in Finder" : "Creada en Finder"), withIntermediateDirectories: false)
        mark("finder-made")
        await pause(2.5)
        mark("end")
        await pause(0.5)
    }

    /// Right-clicks an item inside the app itself (the real pointer never moves), lights up one
    /// entry of the menu and runs it.
    private func showMenu(at index: Int, choosing title: String) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let height = window.contentView?.frame.height, let frame = browser.demoFrame?(index)
        else { return }
        let point = NSPoint(x: frame.midX, y: height - frame.midY)
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                guard let menu, let item = menu.items.first(where: { $0.title == title }) else { return }
                self.mark("menu")
                (self.menu, self.menuItem) = (menu, item)
                // Common modes: the main queue's timers go on while the menu tracks the mouse.
                let light = Timer(timeInterval: 1.1, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        self.menu?.perform(Selector(("highlightItem:")), with: self.menuItem)
                        self.mark("menu-item")
                    }
                }
                let close = Timer(timeInterval: 1.9, repeats: false) { _ in
                    MainActor.assumeIsolated { self.menu?.cancelTracking() }
                }
                RunLoop.main.add(light, forMode: .common)
                RunLoop.main.add(close, forMode: .common)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        if let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) {
            // The split view swallows a synthetic click: ask the view that owns the menu for it.
            var view = window.contentView?.hitTest(point)
            while let current = view {
                if let menu = current.menu(for: event), menu.items.contains(where: { $0.title == title }) {
                    NSMenu.popUpContextMenu(menu, with: event, for: current)
                    break
                }
                view = current.superview
            }
        }
        await pause(0.15)
        await browser.rotate([browser.items[index]], clockwise: true)
        mark("rotated")
    }

    // MARK: Helpers

    private func mark(_ label: String) {
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        var entry: [String: Any] = ["label": label, "t": (seconds * 1000).rounded() / 1000, "items": browser.items.count, "columns": browser.columns]
        // Where the first cells are, in points from the top left of the window: the video draws the pointer over them.
        if let frame = browser.demoFrame {
            entry["cells"] = (0..<min(24, browser.items.count)).map { [frame($0).minX, frame($0).minY, frame($0).width, frame($0).height].map { ($0 * 10).rounded() / 10 } }
        }
        marks.append(entry)
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func setThumbnailSize(_ size: Double) {
        UserDefaults.standard.set(size, forKey: ViewOption.thumbnailSize)
    }

    /// Calls `update` at 60 Hz with an ease-in-out progress from 0 to 1.
    private func animate(_ duration: Double, _ update: (Double) -> Void) async {
        let steps = max(1, Int(duration * 60))
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            update(t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2)
            try? await Task.sleep(for: .seconds(1.0 / 60))
        }
    }
}

/// Records this app's windows only (nothing else on screen) to a movie, without the cursor.
@available(macOS 15.0, *)
final class DemoRecorder: NSObject, SCRecordingOutputDelegate {
    private var stream: SCStream?

    func start(to url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
        else { throw DemoError("No se encontró la pantalla.") }
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, including: ownApp, exceptingWindows: [])

        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.showsCursor = false
        configuration.capturesAudio = false

        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = url
        recording.outputFileType = .mov
        recording.videoCodecType = .h264

        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: recording, delegate: self))
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async throws {
        try await stream?.stopCapture()
        stream = nil
    }

    /// The movie is finalized just after the stream stops: wait until it reads back with a duration.
    func waitForFile(_ url: URL) async throws {
        for _ in 0..<50 {
            if let duration = try? await AVURLAsset(url: url).load(.duration), duration.seconds > 0 { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw DemoError("La grabación no se guardó.")
    }
}
#endif
