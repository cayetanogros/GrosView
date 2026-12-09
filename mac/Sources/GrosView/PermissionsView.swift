import AppKit
import SwiftUI

/// First-launch summary of the folders macOS guards with privacy prompts.
/// Granting them here, once, means browsing never stops for a prompt later.
struct PermissionsView: View {
    let onDone: () -> Void

    @State private var locations: [Permissions.Location] = []
    @State private var fullDiskAccess = Permissions.hasFullDiskAccess
    @State private var requesting = false
    @State private var dragHelper = DragToSettingsPanel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Permisos de acceso")
                .font(.title2.bold())
            Text("macOS pide permiso la primera vez que GrosView abre ciertas carpetas. Concédelos ahora y podrás navegar sin interrupciones.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Acceso total al disco (recomendado)").font(.headline)
                        Text("Un solo ajuste cubre todas las carpetas, nubes y discos, también los que conectes más adelante. Pulsa Abrir Ajustes y arrastra el icono de GrosView a la lista.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if fullDiskAccess {
                        Label("Activado", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Abrir Ajustes") {
                            Permissions.openSettings("Privacy_AllFiles")
                            dragHelper.show()
                        }
                    }
                }
                .padding(4)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("O carpeta por carpeta").font(.headline)
                        Spacer()
                        Button("Pedir permisos") { Task { await requestAll() } }
                            .disabled(requesting || fullDiskAccess)
                    }
                    ForEach(locations) { location in
                        HStack {
                            Label(location.name, systemImage: Locations.symbol(for: location.url))
                            Spacer()
                            statusIcon(fullDiskAccess ? .granted : location.access)
                        }
                    }
                    if !fullDiskAccess, locations.contains(where: { $0.access == .denied }) {
                        HStack {
                            Text("macOS no vuelve a preguntar por una carpeta denegada: actívala en Ajustes.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Abrir Ajustes") { Permissions.openSettings("Privacy_FilesAndFolders") }
                        }
                    }
                }
                .padding(4)
            }

            HStack {
                Spacer()
                Button("Continuar", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .task {
            locations = await Permissions.protectedURLs().map { Permissions.Location(url: $0) }
        }
        .task {
            // Full Disk Access is switched on in System Settings: follow it while the sheet is open.
            while !Task.isCancelled {
                fullDiskAccess = Permissions.hasFullDiskAccess
                if fullDiskAccess { dragHelper.hide() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear { dragHelper.hide() }
    }

    /// One location at a time, so macOS shows its prompts one after another.
    private func requestAll() async {
        requesting = true
        for index in locations.indices {
            locations[index].access = await Permissions.requestAccess(to: locations[index].url)
        }
        requesting = false
    }

    @ViewBuilder
    private func statusIcon(_ access: Permissions.Access) -> some View {
        switch access {
        case .unknown:
            Image(systemName: "circle.dashed").foregroundStyle(.secondary).help("Pendiente")
        case .granted:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Concedido")
        case .denied:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).help("Denegado")
        }
    }
}

enum Permissions {
    nonisolated enum Access: Sendable {
        case unknown, granted, denied
    }

    struct Location: Identifiable {
        let url: URL
        var access = Access.unknown

        var id: String { url.path }
        var name: String { Locations.name(for: url) }
    }

    /// Reading the TCC database requires Full Disk Access, and the attempt never prompts.
    static var hasFullDiskAccess: Bool {
        let database = URL(filePath: NSHomeDirectory())
            .appending(path: "Library/Application Support/com.apple.TCC/TCC.db")
        guard let handle = try? FileHandle(forReadingFrom: database) else { return false }
        try? handle.close()
        return true
    }

    /// Folders macOS asks about: Desktop, Documents, Downloads, iCloud Drive,
    /// cloud storage providers (Dropbox, Google Drive...) and mounted external or network volumes.
    /// Off the main thread: listing cloud folders and network disks can block.
    @concurrent
    static func protectedURLs() async -> [URL] {
        let userFolders = [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory]
            .compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
        return userFolders + Locations.cloud() + Locations.volumes().filter { $0.path != "/" }
    }

    /// Reading the folder triggers the macOS prompt if it was never answered.
    /// The read blocks until the user answers, so it runs off the main thread.
    @concurrent
    static func requestAccess(to url: URL) async -> Access {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
            return .granted
        } catch {
            return .denied
        }
    }

    static func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Small window that floats over System Settings with GrosView's icon, so granting
/// Full Disk Access is one drag into the list instead of browsing for the app with +.
final class DragToSettingsPanel {
    private var panel: NSPanel?

    func show() {
        guard panel == nil, let screen = NSScreen.main else { return }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "GrosView"
        panel.level = .floating
        // Panels hide when their app is in the background, which is exactly when Settings is in front.
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: AppIconDragSource())
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 24, y: visible.minY + 24))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.close()
        panel = nil
    }
}

private struct AppIconDragSource: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                .resizable()
                .frame(width: 56, height: 56)
                // Settings' list accepts the app as a file URL drop.
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                .help("Arrastra a la lista de Acceso total al disco")
            Text("Arrastra este icono a la lista de Acceso total al disco.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 300)
    }
}
