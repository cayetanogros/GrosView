#if DEMO
import AppKit
import AVFoundation
import ScreenCaptureKit

/// Demo build only (`./build-demo.sh`, compiled with `-DDEMO`): plays a scripted tour of the
/// app on sample photos and records the app's own windows, for the presentation video.
/// None of this is in the shipping app.
enum Demo {
    /// Working copy the tour edits; rebuilt from `source` on every run.
    static let root = URL(filePath: "/Users/Shared/Fotos")
    static let source = URL(filePath: "/Users/Shared/GrosView Demo Source")
    static let output = URL(filePath: "/Users/Shared/GrosView Demo Output")
    /// Deleted files go here instead of the person's Trash; the app looks and behaves the same.
    nonisolated static let trashFolder = URL(filePath: "/Users/Shared/GrosView Demo Output/Papelera")
    /// Only a folder carrying this marker is ever deleted by the demo.
    private static let marker = ".grosview-demo"

    static func start(_ browser: Browser) {
        UserDefaults.standard.set(true, forKey: "permissionsReviewed")
        UserDefaults.standard.set(true, forKey: ViewOption.lockGrid)
        UserDefaults.standard.set(false, forKey: ViewOption.tiles)
        UserDefaults.standard.set(140.0, forKey: ViewOption.thumbnailSize)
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

    init(browser: Browser) {
        self.browser = browser
    }

    func run() async {
        do {
            try Demo.prepare()
            setUpSidebar()
            arrangeWindow()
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
        browser.favorites.add(Demo.root.appending(path: "Sesión estudio"))
        browser.favorites.add(Demo.root.appending(path: "Proyecto cliente"))
        browser.setExpanded(Demo.root, true)
        browser.open(Demo.root.appending(path: "Inspiración"))
    }

    /// The main window fills the screen below the menu bar, so every take frames the same.
    private func arrangeWindow() {
        guard let screen = NSScreen.main,
              let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
        else { return }
        window.setFrame(screen.visibleFrame, display: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: The tour

    private var trip: URL { Demo.root.appending(path: "Viaje por Europa") }

    private func index(of name: String) -> Int? {
        browser.items.firstIndex { $0.name == name }
    }

    private func tour() async {
        // 1. Folders: star the trip folder in the sidebar, then open it from Favorites.
        mark("carpetas")
        await pause(1.2)
        // The pointer rests on the trip folder's row inside "Fotos", as a real hover would.
        browser.demoHoverRow = SidebarRowID(section: .favorites, root: Demo.root.path, path: trip.path)
        await pause(1.0)
        browser.favorites.add(trip)
        mark("estrella")
        await pause(1.0)
        browser.demoHoverRow = nil
        await pause(0.4)
        browser.open(trip)
        mark("abre-viaje")
        await pause(3.0)

        // 2. The grid: thumbnail size, then tiles.
        mark("zoom")
        await animate(1.2) { self.setThumbnailSize(140 + 70 * $0) }
        await pause(0.8)
        UserDefaults.standard.set(true, forKey: ViewOption.tiles)
        mark("azulejos")
        await pause(1.4)
        await animate(0.8) { self.setThumbnailSize(210 - 60 * $0) }
        await pause(1.2)

        // 3. Full screen: space, arrows, space.
        if let first = index(of: "IMG_4512.jpg") { browser.select(first) }
        mark("selecciona")
        await pause(0.9)
        browser.toggleViewer()
        mark("espacio")
        await pause(1.7)
        browser.move(.right)
        mark("flecha-1")
        await pause(1.4)
        browser.move(.right)
        mark("flecha-2")
        await pause(1.4)
        browser.toggleViewer()
        mark("cierra-visor")
        await pause(1.3)

        // 4. Culling: three deletes, one undo, then a rubber band and one delete.
        if let target = index(of: "IMG_4517.jpg") { browser.select(target) }
        await pause(0.7)
        for number in 1...3 {
            await browser.deleteSelected()
            mark("borra-\(number)")
            await pause(0.75)
        }
        await pause(0.3)
        await browser.undo()
        mark("deshacer")
        await pause(1.3)
        if let keep = index(of: "IMG_4515.jpg") {
            let columns = max(browser.columns, 1)
            let from = (keep / columns + 1) * columns
            if from < browser.items.count {
                mark("marco")
                await animate(1.4) {
                    self.browser.demoMarquee = DemoMarquee(from: from, to: self.browser.items.count - 1, progress: $0)
                }
                await pause(0.6)
                browser.demoMarquee = nil
                await browser.deleteSelected()
                mark("borra-marco")
                await pause(2.0)
            }
        }

        // 5. Crop: double-click opens the crop tool; drag the frame in; apply.
        if let photo = index(of: "IMG_4515.jpg") {
            browser.select(photo)
            await pause(0.6)
            browser.openItem(at: photo)
            mark("doble-clic")
            await pause(1.1)
            let target = CGRect(x: 0.16, y: 0.1, width: 0.6, height: 0.72)
            mark("recorte-marco")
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
            mark("recorte-aplica")
            await pause(1.8)
            browser.closeViewer()
            mark("cierra-recorte")
            await pause(2.5)
        }
        mark("final")
        await pause(0.5)
    }

    // MARK: Helpers

    private func mark(_ label: String) {
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        marks.append(["label": label, "t": (seconds * 1000).rounded() / 1000, "items": browser.items.count])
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
