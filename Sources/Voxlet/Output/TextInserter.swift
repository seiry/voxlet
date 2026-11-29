import AppKit
import Carbon.HIToolbox
import os

/// Pastes text into the focused app the way Voxt does: pasteboard plus a synthesized ⌘V, a check that the text
/// reached the focused element, then the previous clipboard back if nothing else touched the pasteboard.
enum TextInserter {
    /// When the check cannot tell, give the app this long to read the pasteboard before restoring it.
    private static let restoreDelay: TimeInterval = 0.8
    private static let confirmedRestoreDelay: TimeInterval = 0.15
    private static let activationDelay: TimeInterval = 0.04
    private static let checkQueue = DispatchQueue(label: "voxlet.paste-check", qos: .userInitiated)
    private static let log = Logger(subsystem: "dev.seiry.voxlet", category: "paste")

    enum Outcome {
        case pasted
        /// ⌘V went out but the focused element did not change; the text is left on the clipboard.
        case notInserted
        case copiedOnly
    }

    /// Calls `completion` on the main queue once the paste is checked, at most about a second later.
    static func insert(_ text: String, target: NSRunningApplication?, completion: @escaping (Outcome) -> Void = { _ in }) {
        let pasteboard = NSPasteboard.general
        guard AXIsProcessTrusted() else {
            Clipboard.write(text, to: pasteboard, transient: false)
            completion(.copiedOnly)
            return
        }

        let paste = {
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            checkQueue.async {
                let element = PasteCheck.focusedElement(pid: pid)
                let before = element.map(PasteCheck.read) ?? PasteCheck.Reading()
                DispatchQueue.main.async {
                    post(text, into: element, before: before, pid: pid, completion: completion)
                }
            }
        }

        if let target, target != NSWorkspace.shared.frontmostApplication, !target.isTerminated {
            target.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + activationDelay, execute: paste)
        } else {
            paste()
        }
    }

    private static func post(
        _ text: String, into element: AXUIElement?, before: PasteCheck.Reading, pid: pid_t?,
        completion: @escaping (Outcome) -> Void
    ) {
        let pasteboard = NSPasteboard.general
        let restore = !Prefs.bool(Prefs.keepResultInClipboard)
        let snapshot = restore ? Clipboard.snapshot(pasteboard) : []
        let ours = Clipboard.write(text, to: pasteboard, transient: restore)
        postCommandV()
        let posted = Date()

        checkQueue.async {
            let check = PasteCheck.watch(element, before: before, pid: pid, posted: posted)
            let role = element.flatMap(PasteCheck.role) ?? "none"
            log.notice("""
                paste check \(check.rawValue, privacy: .public) after \(Int(Date().timeIntervalSince(posted) * 1000)) ms: \
                pid \(pid ?? 0), \(role, privacy: .public), readable before \(before.readable)
                """)
            DispatchQueue.main.async {
                if restore, check != .unchanged {
                    let delay = check == .inserted ? confirmedRestoreDelay : restoreDelay
                    let wait = max(0, delay - Date().timeIntervalSince(posted))
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                        guard pasteboard.changeCount == ours else { return }
                        Clipboard.restore(pasteboard, snapshot)
                    }
                }
                completion(check == .unchanged ? .notInserted : .pasted)
            }
        }
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode = CGKeyCode(kVK_ANSI_V)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown) else { continue }
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: HotkeyManager.injectedMarker)
            event.post(tap: .cgAnnotatedSessionEventTap)
        }
    }
}
