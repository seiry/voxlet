import ApplicationServices
import Foundation

/// Whether a synthesized ⌘V reached the focused element, judged from what Accessibility shows of it before and
/// after. The rules follow Voxt's paste check (VoxtNewHelperKit/PasteCheck.swift).
enum PasteCheck {
    enum Outcome: String {
        /// The element changed after ⌘V.
        case inserted
        /// The element reads exactly as before: the text did not arrive.
        case unchanged
        /// Nothing to compare, or an editor whose AX value lags the paste.
        case unknown
    }

    static let window: TimeInterval = 1
    private static let pollInterval: useconds_t = 25_000
    /// A hung app must not hold the check up.
    private static let messagingTimeout: Float = 0.25
    private static let maxDigestedLength = 200_000

    /// One reading of an element; nil where Accessibility gave nothing.
    struct Reading {
        var length: Int?
        var digest: Int?
        var selection: CFRange?
        var marker: Int?

        var readable: Bool { length != nil || selection != nil || marker != nil }
    }

    enum Change {
        case changed
        case same
        case unreadable
    }

    static func focusedElement(pid: pid_t?) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, messagingTimeout)
        if let element = elementAttribute(system, kAXFocusedUIElementAttribute) { return element }
        guard let pid, pid > 0 else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        return elementAttribute(app, kAXFocusedUIElementAttribute)
    }

    static func read(_ element: AXUIElement) -> Reading {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var reading = Reading()
        let count = copy(element, kAXNumberOfCharactersAttribute) as? Int
        if (count ?? 0) <= maxDigestedLength, let value = copy(element, kAXValueAttribute) as? String {
            reading.length = value.utf16.count
            var hasher = Hasher()
            hasher.combine(value)
            reading.digest = hasher.finalize()
        } else {
            reading.length = count
        }
        if let value = copy(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(value as! AXValue, .cfRange, &range) { reading.selection = range }
        }
        // WebKit and Chromium expose the caret only as an opaque marker range; its bytes say where it is.
        if let value = copy(element, "AXSelectedTextMarkerRange"), CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() {
            let range = value as! AXTextMarkerRange
            var bytes = Data()
            for marker in [AXTextMarkerRangeCopyStartMarker(range), AXTextMarkerRangeCopyEndMarker(range)] {
                bytes.append(AXTextMarkerGetBytePtr(marker), count: AXTextMarkerGetLength(marker))
            }
            var hasher = Hasher()
            hasher.combine(bytes)
            reading.marker = hasher.finalize()
        }
        return reading
    }

    static func compare(_ before: Reading, _ after: Reading?) -> Change {
        guard before.readable, let after, after.readable else { return .unreadable }
        var compared = false
        func differs<T: Equatable>(_ a: T?, _ b: T?) -> Bool {
            guard let a, let b else { return false }
            compared = true
            return a != b
        }
        if differs(before.length, after.length) || differs(before.digest, after.digest)
            || differs(before.selection.map { [$0.location, $0.length] }, after.selection.map { [$0.location, $0.length] })
            || differs(before.marker, after.marker) {
            return .changed
        }
        return compared ? .same : .unreadable
    }

    /// Polls `element` for up to `window` after ⌘V. Blocks the calling thread, so run it off the main thread.
    static func watch(_ element: AXUIElement?, before: Reading, pid: pid_t?, posted: Date) -> Outcome {
        guard let element, before.readable else { return .unknown }
        var last: Reading?
        repeat {
            usleep(pollInterval)
            let reading = read(element)
            if compare(before, reading) == .changed { return .inserted }
            last = reading
        } while Date().timeIntervalSince(posted) < window

        let focusMoved = focusedElement(pid: pid).map { !CFEqual($0, element) } ?? true
        if focusMoved || compare(before, last) == .unreadable { return .unknown }
        // Chromium and web editors often take the paste while AX still reads the same.
        if role(element) == "AXWebArea" || copy(element, "AXEditableAncestor") != nil {
            return .unknown
        }
        return .unchanged
    }

    static func role(_ element: AXUIElement) -> String? {
        copy(element, kAXRoleAttribute) as? String
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func elementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
