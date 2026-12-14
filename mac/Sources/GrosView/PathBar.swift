import SwiftUI

/// Puts the folder's path in the toolbar. From macOS 15 it replaces the window's own title
/// (which stays the window's title, for the Window menu) with the name over the path;
/// on macOS 14, which cannot hide that title, the path goes next to it.
struct PathToolbar: ViewModifier {
    let browser: Browser
    /// The toolbar sizes an item to all it asks for (or moves it to its overflow menu), so the
    /// path takes exactly the room there is and folds to fit it.
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .toolbar(removing: .title)
                .toolbar { item(showsName: true) }
        } else {
            content.toolbar { item(showsName: false) }
        }
    }

    @ToolbarContentBuilder
    private func item(showsName: Bool) -> some ToolbarContent {
        let item = ToolbarItem(placement: .navigation) {
            if let folder = browser.folder {
                PathBar(folder: folder, browser: browser, showsName: showsName)
                    .frame(width: maxWidth, alignment: .leading)
            }
        }
        // Plain text like the title it replaces, not a glass button.
        if #available(macOS 26, *) {
            item.sharedBackgroundVisibility(.hidden)
        } else {
            item
        }
    }
}

/// The folder's name over its path. Every folder of the path opens on a click; when the path
/// is too long for the space, its first folders fold into a menu.
struct PathBar: View {
    let folder: URL
    let browser: Browser
    let showsName: Bool

    var body: some View {
        let crumbs = Locations.breadcrumb(for: folder)
        VStack(alignment: .leading, spacing: 1) {
            if showsName {
                Text(Locations.name(for: folder))
                    .font(.headline)
                    .lineLimit(1)
            }
            ViewThatFits(in: .horizontal) {
                // Fewest folded first: the first one that fits wins.
                ForEach(0..<max(crumbs.count, 1), id: \.self) { folded in
                    path(crumbs, folded: folded)
                }
            }
            .font(.subheadline)
        }
    }

    private func path(_ crumbs: [URL], folded: Int) -> some View {
        HStack(spacing: 2) {
            if folded > 0 {
                Menu {
                    ForEach(crumbs.prefix(folded), id: \.path) { url in
                        Button(Locations.name(for: url)) { browser.openAncestor(url) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Carpetas anteriores")
                separator
            }
            ForEach(Array(crumbs.dropFirst(folded).enumerated()), id: \.element.path) { index, url in
                if index > 0 { separator }
                if url.path == folder.path {
                    Text(Locations.name(for: url))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 3) // as the folders before it
                } else {
                    Crumb(title: Locations.name(for: url)) { browser.openAncestor(url) }
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var separator: some View {
        Image(systemName: "chevron.compact.right")
            .foregroundStyle(.tertiary)
    }
}

/// A folder of the path: secondary text that lights up under the pointer.
private struct Crumb: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(hovering ? .primary : .secondary)
                .padding(.horizontal, 3)
                .background(hovering ? Color.secondary.opacity(0.15) : .clear, in: .rect(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Abrir \(title)")
    }
}
