import AppKit
import SwiftUI

/// The red recording dot. Core Animation pulses it in the window server; a SwiftUI `repeatForever` redraws the whole
/// panel in this process on every frame, and goes on after the panel is hidden.
struct RecordingDot: NSViewRepresentable {
    let active: Bool

    func makeNSView(context: Context) -> PulsingDotView { PulsingDotView() }

    func updateNSView(_ view: PulsingDotView, context: Context) { view.active = active }
}

final class PulsingDotView: NSView {
    static let pulseKey = "pulse"

    var active = false {
        didSet {
            guard active != oldValue else { return }
            needsDisplay = true
            updatePulse()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = (active ? NSColor.systemRed : .secondaryLabelColor).cgColor
        layer?.cornerRadius = bounds.height / 2
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulse()
    }

    private func updatePulse() {
        layer?.removeAnimation(forKey: Self.pulseKey)
        guard active, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.35
        pulse.duration = 0.8
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.isRemovedOnCompletion = false
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(pulse, forKey: Self.pulseKey)
    }
}
