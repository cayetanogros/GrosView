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
        #else
        browser.open(FileManager.default.homeDirectoryForCurrentUser)
        #endif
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
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    let browser: Browser
    @State private var viewer = ViewerPresenter()
    /// False until the permissions summary is closed once; the app menu sets it back to show it again.
    @AppStorage("permissionsReviewed") private var permissionsReviewed = false

    var body: some View {
        NavigationSplitView {
            SidebarView(browser: browser)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            GridView(browser: browser)
        }
        .navigationTitle(browser.folder.map(Locations.name(for:)) ?? "GrosView")
        .navigationSubtitle(browser.folder?.path ?? "")
        .toolbar {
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
        .sheet(isPresented: Binding(get: { !permissionsReviewed }, set: { permissionsReviewed = !$0 })) {
            PermissionsView { permissionsReviewed = true }
        }
        // Back from another app (e.g. after editing an image in Preview): pick up its changes.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browser.refresh()
        }
    }

    private var multiSelectMode: Binding<Bool> {
        Binding(get: { browser.multiSelectMode }, set: { browser.multiSelectMode = $0 })
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { browser.errorMessage != nil }, set: { if !$0 { browser.errorMessage = nil } })
    }
}
