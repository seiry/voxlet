import AppKit
import Carbon.HIToolbox

/// `Voxlet --hotkey-selftest [--out result.json]` installs the real event tap, which must pass the tap-list check,
/// then posts a press and release of ⌃⌥⌘F19 (a chord nothing else uses) and expects the router to start and stop a
/// hold. Needs Accessibility; the shortcut is registered for this run only.
enum HotkeySelfTest {
    private static let chord = Hotkey(keyCode: UInt16(kVK_F19), modifiers: [.leftControl, .leftOption, .leftCommand])
    /// Device-independent and device-dependent bits for left ⌃, ⌥ and ⌘, as a keyboard sends them.
    private static let chordFlags = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x1
        | CGEventFlags.maskAlternate.rawValue | 0x20 | CGEventFlags.maskCommand.rawValue | 0x8)

    static func run(arguments: [String]) -> Int32 {
        let outPath = arguments.firstIndex(of: "--out").flatMap { arguments.count > $0 + 1 ? arguments[$0 + 1] : nil }
        let app = NSApplication.shared
        app.finishLaunching()
        if let data = try? JSONEncoder().encode(chord) {
            UserDefaults.standard.register(defaults: [Prefs.hotkey: data, Prefs.hotkeyBehavior: HotkeyBehavior.longPress.rawValue])
        }

        let manager = HotkeyManager.shared
        var starts = 0
        var stops = 0
        manager.isRecording = { starts > stops }
        manager.onStart = { starts += 1 }
        manager.onStop = { stops += 1 }
        manager.install()
        pump(seconds: 1)

        var failures: [String] = []
        if !manager.isTapInstalled {
            failures.append(manager.keyEventsWithheld ? "the tap lost its key events (Input Monitoring)" : "no tap (Accessibility)")
        } else {
            post(keyDown: true)
            pump(seconds: 0.4)
            if starts != 1 { failures.append("press: \(starts) starts, expected 1") }
            post(keyDown: false)
            pump(seconds: 0.4)
            if stops != 1 { failures.append("release: \(stops) stops, expected 1") }
        }

        let report: [String: Any] = [
            "accessibility": AXIsProcessTrusted(),
            "tapInstalled": manager.isTapInstalled,
            "keyEventsWithheld": manager.keyEventsWithheld,
            "starts": starts,
            "stops": stops,
            "failures": failures,
            "passed": failures.isEmpty,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            if let outPath { try? data.write(to: URL(fileURLWithPath: outPath)) }
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return failures.isEmpty ? 0 : 1
    }

    private static func post(keyDown: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_F19), keyDown: keyDown) else { return }
        event.flags = chordFlags
        event.post(tap: .cghidEventTap)
    }

    private static func pump(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }
}
