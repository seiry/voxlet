import CoreGraphics
import Foundation

/// macOS can create an event tap yet strip the key events the app may not see (Accessibility granted, Input
/// Monitoring not): the tap is non-nil and modifier flags still arrive, but plain keys never do. So a created tap
/// is checked against the system's tap list, as in Voxt (VoxtNewHelperKit/EventTapValidation.swift).
enum EventTapValidation {
    /// The installed taps, or nil when the list cannot be read. Reading it needs no permission.
    static func currentTaps() -> [CGEventTapInformation]? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success else { return nil }
        guard count > 0 else { return [] }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return nil }
        return Array(taps.prefix(Int(count)))
    }

    /// Whether exactly one new tap of this process at this location kept every requested event.
    static func newTapHasRequiredEvents(
        eventMask: CGEventMask,
        location: CGEventTapLocation,
        previousTapIDs: Set<UInt32>,
        installedTaps: [CGEventTapInformation]
    ) -> Bool {
        let pid = ProcessInfo.processInfo.processIdentifier
        let candidates = installedTaps.filter {
            $0.tappingProcess == pid && $0.tapPoint == location && $0.options == .defaultTap
                && !previousTapIDs.contains($0.eventTapID)
        }
        guard candidates.count == 1, let installed = candidates.first else { return false }
        return installed.eventsOfInterest & eventMask == eventMask
    }
}
