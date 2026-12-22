import AppKit
import Carbon.HIToolbox

/// `Voxlet --window-selftest [--out result.json]` drives the real windows with key events: editing shortcuts in a
/// speaker field, ⌘, ⌘W and ⌘Q, plus the CPU the meeting panel costs while recording and once hidden. It takes the
/// focus for about 20 seconds; the clipboard is put back. ⌘Q comes last, so surviving it is a failure.
enum WindowSelfTest {
    private static let maxRecordingCPU = 3.0
    private static let maxHiddenCPU = 1.0
    private static let cpuWindow: TimeInterval = 4

    private static var failures: [String] = []
    private static var report: [String: Any] = [:]

    static func run(arguments: [String]) -> Int32 {
        let outPath = arguments.firstIndex(of: "--out").flatMap { arguments.count > $0 + 1 ? arguments[$0 + 1] : nil }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // AppDelegate is attached after the launch notification, or it would install the dictation hotkey.
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: app, queue: nil
        ) { _ in
            Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in exit(runChecks(app, outPath)) }
        }
        app.run()
        NotificationCenter.default.removeObserver(observer)
        return 1
    }

    private static func runChecks(_ app: NSApplication, _ outPath: String?) -> Int32 {
        let delegate = AppDelegate()
        app.delegate = delegate
        delegate.setUpMainMenu()

        let clipboard = Clipboard.snapshot(.general)
        checkPanelCPU()
        checkEditing()
        checkClosing()
        checkQuitDuringMeeting(delegate)
        Clipboard.restore(.general, clipboard)

        write(to: outPath)
        if failures.isEmpty {
            press(kVK_ANSI_Q, .maskCommand)
            pump(seconds: 1)
            failures.append("⌘Q: the app is still running")
            write(to: outPath)
        }
        return 1
    }

    // MARK: - Scenarios

    private static func checkPanelCPU() {
        let meeting = MeetingController()
        let panel = MeetingPanelController(meeting: meeting)
        load(meeting, .recording)
        panel.show()
        let recording = cpuPercent()
        expect(recording < maxRecordingCPU, "panel while recording: \(recording)% CPU")
        expect(isPulsing(), "panel while recording: the dot does not pulse")

        load(meeting, .paused)
        pump(seconds: 0.3)
        expect(!isPulsing(), "panel while paused: the dot still pulses")

        load(meeting, .recording)
        pump(seconds: 0.3)
        load(meeting, .idle)
        panel.hide()
        let hidden = cpuPercent()
        expect(hidden < maxHiddenCPU, "panel hidden after the meeting: \(hidden)% CPU")

        load(meeting, .recording)
        panel.show()
        pump(seconds: 0.5)
        expect(isPulsing(), "panel in the next meeting: the dot does not pulse")
        panel.hide()
        report["cpuRecording"] = recording
        report["cpuHidden"] = hidden
    }

    private static let meetingWindows = MeetingDetailWindowController()

    private static func checkEditing() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voxlet-window-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        meetingWindows.show(record: MeetingPreviews.record, folder: folder, on: nil)
        pump(until: { NSApp.isActive && NSApp.keyWindow != nil }, timeout: 5)
        pump(seconds: 0.5)
        guard let window = NSApp.keyWindow, let field = textField(in: window.contentView) else {
            return failures.append("editing: no speaker field in a key window")
        }
        window.makeFirstResponder(field)
        let original = field.stringValue
        func text() -> String { field.currentEditor()?.string ?? field.stringValue }

        press(kVK_ANSI_A, .maskCommand)
        type("n", kVK_ANSI_N)
        type("o", kVK_ANSI_O)
        expect(text() == "no", "typing over ⌘A: \(text())")
        for _ in 0..<3 where text() != original { press(kVK_ANSI_Z, .maskCommand) }
        expect(text() == original, "⌘Z: \(text()), expected \(original)")
        for _ in 0..<3 where text() != "no" { press(kVK_ANSI_Z, [.maskCommand, .maskShift]) }
        expect(text() == "no", "⇧⌘Z: \(text()), expected no")

        press(kVK_ANSI_A, .maskCommand)
        press(kVK_ANSI_X, .maskCommand)
        expect(text().isEmpty, "⌘X: \(text()) left in the field")
        press(kVK_ANSI_V, .maskCommand)
        press(kVK_ANSI_V, .maskCommand)
        expect(text() == "nono", "⌘V twice: \(text())")
        press(kVK_ANSI_A, .maskCommand)
        press(kVK_ANSI_C, .maskCommand)
        expect(NSPasteboard.general.string(forType: .string) == "nono", "⌘C: the field is not on the clipboard")
        try? FileManager.default.removeItem(at: folder)
    }

    private static func checkClosing() {
        let meeting = NSApp.keyWindow
        press(kVK_ANSI_Comma, .maskCommand)
        pump(until: { NSApp.keyWindow != nil && NSApp.keyWindow !== meeting }, timeout: 2)
        guard let settings = NSApp.keyWindow, settings !== meeting else {
            return failures.append("⌘,: the settings window did not open")
        }
        press(kVK_ANSI_W, .maskCommand)
        pump(seconds: 0.5)
        expect(!settings.isVisible, "⌘W: the settings window is still open")
        expect(meeting?.isVisible == true, "⌘W: closed the meeting window too")
        expect(NSApp.activationPolicy() == .regular, "⌘W: a meeting window is open but the app left the Dock")
        expect(NSApp.keyWindow === meeting, "⌘W: the meeting window did not take the focus back (app active: \(NSApp.isActive), "
            + "on this space: \(meeting?.isOnActiveSpace == true), key: \(NSApp.keyWindow?.title ?? "none"))")

        press(kVK_ANSI_W, .maskCommand)
        pump(seconds: 0.5)
        expect(meeting?.isVisible == false, "⌘W: the meeting window is still open")
        if !Prefs.bool(Prefs.showInDock) {
            expect(NSApp.activationPolicy() == .accessory, "⌘W: no window is left but the app stays in the Dock")
        }
    }

    private static func checkQuitDuringMeeting(_ delegate: AppDelegate) {
        load(delegate.meeting, .recording)
        var asked = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let alert = NSApp.modalWindow else { return }
            asked = true
            alert.performKeyEquivalent(with: keyDown("\u{1b}", kVK_Escape, in: alert))
        }
        let reply = delegate.applicationShouldTerminate(NSApp)
        expect(asked, "quit during a meeting: no confirmation")
        expect(reply == .terminateCancel, "quit during a meeting: Escape did not cancel")
        load(delegate.meeting, .idle)
        expect(delegate.applicationShouldTerminate(NSApp) == .terminateNow, "quit without a meeting: held back")
    }

    // MARK: - Helpers

    private static func expect(_ condition: Bool, _ failure: String) {
        if !condition { failures.append(failure) }
    }

    private static func load(_ meeting: MeetingController, _ state: MeetingController.State) {
        meeting.loadPreview(state: state, lines: MeetingPreviews.lines, interim: nil, notes: MeetingPreviews.notes, elapsed: 1_423)
    }

    private static func isPulsing() -> Bool {
        func pulses(_ layer: CALayer?) -> Bool {
            guard let layer else { return false }
            let opacity = layer.animation(forKey: PulsingDotView.pulseKey)
            return opacity?.repeatCount == .infinity || (layer.sublayers ?? []).contains(where: pulses)
        }
        return NSApp.windows.contains { $0.isVisible && $0 is NSPanel && pulses($0.contentView?.layer) }
    }

    private static func textField(in view: NSView?) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view?.subviews.lazy.compactMap(textField).first
    }

    /// Shortcuts go through CGEvent like a real keyboard's: SwiftUI takes a hand-made ⌘C for a button's ⇧⌘C.
    private static func press(_ keyCode: Int, _ modifiers: CGEventFlags) {
        for down in [true, false] {
            guard let key = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: down) else { continue }
            key.flags = modifiers
            NSEvent(cgEvent: key).map(NSApp.sendEvent)
        }
        pump(seconds: 0.1)
    }

    private static func type(_ character: String, _ keyCode: Int) {
        guard let window = NSApp.keyWindow else { return }
        NSApp.sendEvent(keyDown(character, keyCode, in: window))
        pump(seconds: 0.1)
    }

    private static func keyDown(_ character: String, _ keyCode: Int, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil, characters: character,
                         charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(keyCode))!
    }

    private static func cpuPercent() -> Double {
        pump(seconds: 1)
        let start = cpuSeconds()
        pump(seconds: cpuWindow)
        return ((cpuSeconds() - start) / cpuWindow * 1000).rounded() / 10
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    /// Key events from the keyboard are dropped: `press` sends its own, and someone may be typing.
    private static func pump(until done: () -> Bool = { false }, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(), Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: min(deadline, Date().addingTimeInterval(0.1)), inMode: .default, dequeue: true) {
                if event.type != .keyDown, event.type != .keyUp { NSApp.sendEvent(event) }
            }
        }
    }

    private static func pump(seconds: TimeInterval) {
        pump(timeout: seconds)
    }

    private static func write(to path: String?) {
        report["failures"] = failures
        report["passed"] = failures.isEmpty
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return }
        if let path { try? data.write(to: URL(fileURLWithPath: path)) }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}
