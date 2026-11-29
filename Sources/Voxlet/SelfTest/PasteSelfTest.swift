import AppKit

/// `Voxlet --paste-selftest [--out result.json]` pastes through TextInserter twice, for real: into a TextEdit
/// document (the check must see the text arrive, and the clipboard, an image plus text, must come back byte for
/// byte), and into a read-only text view of its own (the check must see nothing arrive and leave the text on the
/// clipboard). Needs Accessibility and an unlocked screen; the user's clipboard is put back afterwards.
enum PasteSelfTest {
    private static let dictated = "Voxlet 粘贴自检 ✓ mixed 中英 text"
    private static let initialText = "Before the cursor. "

    /// The text of the element focused in `app`, which is the test document once it has the focus.
    private static func documentText(_ app: NSRunningApplication) -> String? {
        guard let element = PasteCheck.focusedElement(pid: app.processIdentifier) else { return nil }
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
        return value as? String
    }

    static func run(arguments: [String]) -> Int32 {
        let outPath = arguments.firstIndex(of: "--out").flatMap { arguments.count > $0 + 1 ? arguments[$0 + 1] : nil }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()

        let pasteboard = NSPasteboard.general
        let userClipboard = Clipboard.snapshot(pasteboard)
        defer { Clipboard.restore(pasteboard, userClipboard) }

        var report: [String: Any] = ["accessibility": AXIsProcessTrusted()]
        var failures: [String] = []
        if !AXIsProcessTrusted() { failures.append("Accessibility is not granted to this process") }

        if failures.isEmpty {
            let textEdit = pasteIntoTextEdit(pasteboard)
            report["textEdit"] = textEdit.report
            failures += textEdit.failures
            let readOnly = pasteIntoReadOnlyView(pasteboard)
            report["readOnly"] = readOnly.report
            failures += readOnly.failures
        }

        report["failures"] = failures
        report["passed"] = failures.isEmpty
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            if let outPath { try? data.write(to: URL(fileURLWithPath: outPath)) }
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return failures.isEmpty ? 0 : 1
    }

    // MARK: - Scenarios

    private static func pasteIntoTextEdit(_ pasteboard: NSPasteboard) -> (report: [String: Any], failures: [String]) {
        var failures: [String] = []
        let document = FileManager.default.temporaryDirectory.appendingPathComponent("voxlet-paste-selftest-\(UUID().uuidString).txt")
        try? initialText.write(to: document, atomically: true, encoding: .utf8)
        guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            return ([:], ["TextEdit not found"])
        }
        var opened: NSRunningApplication?
        let configuration = NSWorkspace.OpenConfiguration()
        // Without this TextEdit reopens the previous run's windows and the focus wanders between them.
        configuration.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        NSWorkspace.shared.open([document], withApplicationAt: editor, configuration: configuration) { app, _ in
            opened = app
        }
        pump(until: {
            guard let opened, NSWorkspace.shared.frontmostApplication == opened else { return false }
            return documentText(opened)?.hasPrefix(initialText) ?? false
        }, timeout: 15)
        guard let target = opened else { return ([:], ["TextEdit did not open"]) }
        let ready = documentText(target)?.hasPrefix(initialText) ?? false
        if !ready { failures.append("TextEdit: the test document never took the focus") }

        let seeded = seedClipboard(pasteboard)
        let started = Date()
        let outcome = insert(dictated, target: target)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        // Only a confirmed paste restores this soon; an unconfirmed one waits 0.8 s.
        pump(seconds: 0.3)

        let value = documentText(target) ?? ""
        let restored = Clipboard.snapshot(pasteboard)
        if outcome != .pasted { failures.append("TextEdit: outcome \(String(describing: outcome)), expected pasted") }
        if !value.contains(dictated) { failures.append("TextEdit: the document does not contain the dictated text") }
        if restored != seeded { failures.append("TextEdit: the clipboard was not restored byte for byte") }

        target.terminate()
        pump(until: { target.isTerminated }, timeout: 5)
        try? FileManager.default.removeItem(at: document)
        return ([
            "outcome": String(describing: outcome),
            "checkMs": elapsed,
            "documentHasText": value.contains(dictated),
            "documentValue": String(value.prefix(200)),
            "clipboardRestored": restored == seeded,
            "clipboardAfter": restored.map { $0.mapValues(\.count).map { "\($0.key.rawValue)=\($0.value)" }.sorted() },
            "clipboardString": pasteboard.string(forType: .string) ?? "",
            "clipboardTypes": seeded.first.map { $0.keys.map(\.rawValue).sorted() } ?? [],
        ], failures)
    }

    private static func pasteIntoReadOnlyView(_ pasteboard: NSPasteboard) -> (report: [String: Any], failures: [String]) {
        var failures: [String] = []
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 420, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
        view.string = "A read-only note that ignores ⌘V."
        view.isEditable = false
        view.isSelectable = true
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 5, length: 0))
        NSApp.activate(ignoringOtherApps: true)
        pump(until: { NSWorkspace.shared.frontmostApplication == .current && window.isKeyWindow }, timeout: 5)
        pump(seconds: 0.5)

        seedClipboard(pasteboard)
        let outcome = insert(dictated, target: .current)
        pump(seconds: 1)
        let onClipboard = pasteboard.string(forType: .string)
        let transient = pasteboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) ?? false
        if outcome != .notInserted { failures.append("read-only: outcome \(String(describing: outcome)), expected notInserted") }
        if onClipboard != dictated { failures.append("read-only: the dictated text was not left on the clipboard") }
        if view.string.contains(dictated) { failures.append("read-only: the view changed") }
        window.orderOut(nil)
        return ([
            "outcome": String(describing: outcome),
            "textLeftOnClipboard": onClipboard == dictated,
            "markedTransient": transient,
        ], failures)
    }

    // MARK: - Helpers

    /// An image and a string in one item, as a screenshot copied with a caption might be.
    @discardableResult
    private static func seedClipboard(_ pasteboard: NSPasteboard) -> Clipboard.Snapshot {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }
        let png = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) ?? Data()
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setString("the clipboard before dictation", forType: .string)
        pasteboard.writeObjects([item])
        return Clipboard.snapshot(pasteboard)
    }

    private static func insert(_ text: String, target: NSRunningApplication) -> TextInserter.Outcome? {
        var outcome: TextInserter.Outcome?
        TextInserter.insert(text, target: target) { outcome = $0 }
        pump(until: { outcome != nil }, timeout: 5)
        return outcome
    }

    /// Runs the run loop and dispatches events: this mode has no NSApplication.run(), and both our own window's
    /// ⌘V and Accessibility requests into this process need the main thread.
    private static func pump(until done: () -> Bool = { false }, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(), Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    private static func pump(seconds: TimeInterval) {
        pump(timeout: seconds)
    }
}
