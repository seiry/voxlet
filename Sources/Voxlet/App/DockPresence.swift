import AppKit

/// Voxlet sits in the Dock while a settings or meeting window is open, or always when the user asked for that.
enum DockPresence {
    static func windowWillClose(_ closing: NSWindow?) {
        guard !Prefs.bool(Prefs.showInDock) else { return }
        let othersOpen = NSApp.windows.contains { window in
            window !== closing && window.styleMask.contains(.titled) && (window.isVisible || window.isMiniaturized)
        }
        if !othersOpen { NSApp.setActivationPolicy(.accessory) }
    }
}
