import AppKit

/// AppKit routes ⌘Z, ⌘C, ⌘W, ⌘Q and the rest through the main menu, so the app needs one even while it lives in
/// the menu bar. Items without a target go to the focused view, its window, then the app delegate.
enum MainMenu {
    static func make() -> NSMenu {
        let menu = NSMenu()
        for submenu in [app(), edit(), window()] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }

    private static func app() -> NSMenu {
        let menu = NSMenu(title: "Voxlet")
        add(to: menu, "About Voxlet", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        menu.addItem(.separator())
        add(to: menu, "Settings…", #selector(AppDelegate.openSettings), ",")
        menu.addItem(.separator())
        add(to: menu, "Hide Voxlet", #selector(NSApplication.hide(_:)), "h")
        add(to: menu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(to: menu, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        menu.addItem(.separator())
        add(to: menu, "Quit Voxlet", #selector(NSApplication.terminate(_:)), "q")
        return menu
    }

    private static func edit() -> NSMenu {
        let menu = NSMenu(title: L10n.t("Edit"))
        add(to: menu, "Undo", Selector(("undo:")), "z")
        add(to: menu, "Redo", Selector(("redo:")), "Z")
        menu.addItem(.separator())
        add(to: menu, "Cut", #selector(NSText.cut(_:)), "x")
        add(to: menu, "Copy", #selector(NSText.copy(_:)), "c")
        add(to: menu, "Paste", #selector(NSText.paste(_:)), "v")
        add(to: menu, "Select All", #selector(NSText.selectAll(_:)), "a")
        return menu
    }

    private static func window() -> NSMenu {
        let menu = NSMenu(title: L10n.t("Window"))
        add(to: menu, "Close", #selector(NSWindow.performClose(_:)), "w")
        add(to: menu, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(to: menu, "Zoom", #selector(NSWindow.performZoom(_:)))
        return menu
    }

    private static func add(to menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                            _ modifiers: NSEvent.ModifierFlags = .command) {
        menu.addItem(withTitle: L10n.t(title), action: action, keyEquivalent: key).keyEquivalentModifierMask = modifiers
    }
}
