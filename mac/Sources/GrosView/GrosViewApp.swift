import SwiftUI

@main
struct GrosViewApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var browser: Browser
    @AppStorage("permissionsReviewed") private var permissionsReviewed = false

    init() {
        let browser = Browser()
        #if DEMO
        Demo.start(browser)
        #endif
        // The home folder is opened by ContentView once the window is up (see openInBackground).
        KeyboardControl.install(on: browser)
        _browser = State(initialValue: browser)
    }

    var body: some Scene {
        Window("GrosView", id: "main") {
            ContentView(browser: browser)
                .frame(minWidth: 700, minHeight: 450)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Permisos…") { permissionsReviewed = false }
            }
            CommandGroup(replacing: .newItem) {
                Button("Nueva carpeta…") { browser.promptNewFolder() }
                    .keyboardShortcut("n", modifiers: [.shift, .command])
                    .disabled(browser.folder == nil || browser.isViewing)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Deshacer") { Task { await browser.undo() } }
                    .keyboardShortcut("z")
                    .disabled(!browser.canUndo)
            }
            CommandMenu("Favoritos") {
                Button("Añadir a Favoritos") {
                    browser.addSelectionToFavorites(sidebarFocused: KeyboardControl.sidebarHasFocus)
                }
                .keyboardShortcut("t", modifiers: [.control, .command])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Bring the window to the front: launched from Finder over another app it could open behind it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    let browser: Browser
    @State private var viewer = ViewerPresenter()
    /// Width of the content column: the path in the toolbar folds to fit above it.
    @State private var detailWidth: CGFloat = 0
    /// False until the permissions summary is closed once; the app menu sets it back to show it again.
    @AppStorage("permissionsReviewed") private var permissionsReviewed = false

    var body: some View {
        NavigationSplitView {
            SidebarView(browser: browser)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            GridView(browser: browser)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
        }
        .overlay {
            if let progress = browser.transferProgress {
                TransferPanel(progress: progress).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: browser.transferProgress?.id)
        .navigationTitle(browser.folder.map(Locations.name(for:)) ?? "GrosView")
        // Room left beside the Nueva carpeta and Multiselección buttons and the toolbar's margins.
        .modifier(PathToolbar(browser: browser, maxWidth: max(detailWidth - 260, 120)))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    browser.promptNewFolder()
                } label: {
                    Label("Nueva carpeta", systemImage: "folder.badge.plus")
                }
                .help("Nueva carpeta en esta carpeta (⇧⌘N)")
                .disabled(browser.folder == nil || browser.isViewing)
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: multiSelectMode) {
                    Label("Multiselección", systemImage: browser.multiSelectMode ? "checkmark.circle.fill" : "checkmark.circle")
                        .labelStyle(.titleAndIcon)
                }
                .help("Selección múltiple: cada clic añade o quita un elemento, sin pulsar Cmd")
            }
        }
        .onChange(of: browser.isViewing) { _, viewing in
            if viewing {
                viewer.show(browser)
            } else {
                viewer.hide()
            }
        }
        .alert("No se pudo completar la acción", isPresented: errorShown) {
            Button("OK") {}
        } message: {
            Text(browser.errorMessage ?? "")
        }
        .alert("Nueva carpeta", isPresented: namingFolder) {
            TextField("Nombre", text: newFolderName)
            Button("Crear") {
                if let name = browser.newFolderName { browser.createFolder(named: name) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se creará en \(browser.folder.map(Locations.name(for:)) ?? "").")
        }
        .alert("Renombrar", isPresented: renaming) {
            TextField("Nombre", text: Binding(get: { browser.newName }, set: { browser.newName = $0 }))
            Button("Renombrar") {
                // Read now: closing the prompt clears them.
                if let item = browser.renaming {
                    let name = browser.newName
                    Task { await browser.rename(item, to: name) }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Nuevo nombre para \(browser.renaming?.name ?? "").")
        }
        .sheet(isPresented: Binding(get: { !permissionsReviewed }, set: { permissionsReviewed = !$0 })) {
            PermissionsView { permissionsReviewed = true }
        }
        .task { await DragCopies.removeOld() }
        // Home folder, listed once the window is up so a slow listing can't keep it from showing.
        .task {
            #if !DEMO
            if browser.folder == nil {
                await browser.openInBackground(FileManager.default.homeDirectoryForCurrentUser)
            }
            #endif
        }
        // Back from another app (e.g. after editing an image in Preview): pick up its changes.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browser.refreshAll()
        }
        // Changes made in Finder or any other app show at once, without coming back to this one.
        .onChange(of: browser.watchedFolders, initial: true) { _, folders in browser.watch(folders) }
    }

    private var multiSelectMode: Binding<Bool> {
        Binding(get: { browser.multiSelectMode }, set: { browser.multiSelectMode = $0 })
    }

    private var namingFolder: Binding<Bool> {
        Binding(get: { browser.newFolderName != nil }, set: { if !$0 { browser.newFolderName = nil } })
    }

    private var renaming: Binding<Bool> {
        Binding(get: { browser.renaming != nil }, set: { if !$0 { browser.cancelRename() } })
    }

    private var newFolderName: Binding<String> {
        Binding(get: { browser.newFolderName ?? "" }, set: { browser.newFolderName = $0 })
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { browser.errorMessage != nil }, set: { if !$0 { browser.errorMessage = nil } })
    }
}
