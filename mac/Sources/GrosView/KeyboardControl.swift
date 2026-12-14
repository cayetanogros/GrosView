import AppKit

/// Routes the keyboard-only workflow to the browser.
/// Grid focused: keys act on files. Sidebar focused: native list navigation, right and left
/// expand and collapse the folder, and backspace removes the favorite (never the folder).
/// Cmd+Z and Ctrl+Cmd+T are not handled here: they are menu commands.
enum KeyboardControl {
    /// SwiftUI's sidebar List is an NSTableView (outline view) underneath.
    static var sidebarHasFocus: Bool {
        NSApp.keyWindow?.firstResponder is NSTableView
    }

    static func install(on browser: Browser) {
        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event, browser) ? nil : event
        }
    }

    private static func handle(_ event: NSEvent, _ browser: Browser) -> Bool {
        guard NSApp.modalWindow == nil,
              let window = NSApp.keyWindow, window.attachedSheet == nil,
              !(window.firstResponder is NSText)
        else { return false }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.keyCode == Key.up, !browser.isViewing {
            browser.goUp()
            return true
        }
        if browser.isCropping {
            // Only Return and Esc mean something here; other plain keys must not navigate or delete.
            switch event.keyCode {
            case Key.return, Key.enter: Task { await browser.applyCrop() }
            case Key.escape: browser.cancelCrop()
            default: if !modifiers.isEmpty { return false }
            }
            return true
        }
        if sidebarHasFocus {
            guard modifiers.isEmpty, let folder = browser.folder else { return false }
            switch event.keyCode {
            // The tree's rows are plain list rows (see `SidebarRow`), so the list does not expand them itself.
            case Key.right: browser.setExpanded(folder, true)
            case Key.left: browser.setExpanded(folder, false)
            case Key.backspace:
                guard !event.isARepeat, browser.favorites.contains(folder) else { return false }
                browser.removeFavorite(folder)
            default: return false
            }
            return true
        }
        if !browser.isViewing {
            if modifiers == .command, event.keyCode == Key.a {
                browser.selectAll()
                return true
            }
            if modifiers == .shift, let direction = Key.direction(event.keyCode) {
                browser.move(direction, extending: true)
                return true
            }
        }
        guard modifiers.isEmpty else { return false }

        if let direction = Key.direction(event.keyCode) {
            browser.move(direction)
            return true
        }
        switch event.keyCode {
        // Ignore key repeat so holding space or backspace can't fire a burst.
        case Key.space: if !event.isARepeat { browser.toggleViewer() }
        case Key.c: if !browser.startCrop() { NSSound.beep() }
        case Key.backspace: if !event.isARepeat { Task { await browser.deleteSelected() } }
        case Key.escape:
            guard browser.isViewing else { return false }
            browser.closeViewer()
        case Key.return, Key.enter:
            guard !browser.isViewing else { return false }
            browser.openSelected()
        default:
            return false
        }
        return true
    }
}

private enum Key {
    static let a: UInt16 = 0
    static let c: UInt16 = 8
    static let `return`: UInt16 = 36
    static let space: UInt16 = 49
    static let backspace: UInt16 = 51
    static let escape: UInt16 = 53
    static let enter: UInt16 = 76
    static let left: UInt16 = 123
    static let right: UInt16 = 124
    static let down: UInt16 = 125
    static let up: UInt16 = 126
}

extension Key {
    static func direction(_ keyCode: UInt16) -> Browser.Direction? {
        switch keyCode {
        case left: .left
        case right: .right
        case up: .up
        case down: .down
        default: nil
        }
    }
}
