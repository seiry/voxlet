import AppKit

/// Owns one dictation at a time: mic → Gemini Live → paste, with the overlay reflecting each step.
final class RecordingController: ObservableObject {
    enum State {
        case idle
        case recording
        case finishing
    }

    /// Voxt waits this long after the key is released so the last syllable reaches the tap.
    private static let stopDrainDelay: TimeInterval = 0.18
    private static let errorStatusDuration: TimeInterval = 4

    @Published private(set) var state: State = .idle

    let overlay = OverlayWindowController()
    private let toast = ToastWindowController()
    private let capture = AudioCapture()
    private var session: GeminiLiveSession?
    private var targetApp: NSRunningApplication?

    var isRecording: Bool { state == .recording }

    func toggle() {
        switch state {
        case .idle: start()
        case .recording: stop()
        case .finishing: break
        }
    }

    func start() {
        guard state == .idle else { return }
        // As in Voxt, a short selection turns the shortcut into "add to vocabulary"; anything longer is text to
        // dictate over, and an invalid selection falls through to dictation.
        if let term = SelectionReader.selectedText().flatMap(VocabularyStore.selectionCandidate) {
            switch VocabularyStore.shared.add(term) {
            case .added(let added):
                toast.show(L10n.format("Added to vocabulary: %@", added))
                Sounds.play()
                return
            case .duplicate(let existing):
                toast.show(L10n.format("Already in vocabulary: %@", existing))
                return
            case .invalid:
                break
            }
        }

        let config = Prefs.liveConfig()
        if let problem = config.validationError {
            overlay.showStatus(problem, hideAfter: Self.errorStatusDuration)
            return
        }
        guard Permissions.isGranted(.microphone) else {
            overlay.showStatus(L10n.t("Microphone access is needed. Grant it, then try again."), hideAfter: Self.errorStatusDuration)
            Permissions.request(.microphone)
            return
        }

        targetApp = NSWorkspace.shared.frontmostApplication
        let session = GeminiLiveSession(config: config)
        session.onTranscript = { [weak self] text in self?.overlay.updateTranscript(text) }
        session.onFailure = { [weak self] error in self?.handleRuntimeFailure(error) }
        session.onInterrupted = { [weak self] partial in self?.handleInterrupted(partial) }
        capture.onPCM = { [weak session] pcm in session?.sendAudio(pcm) }
        capture.onSpectrum = { [weak self] bands in self?.overlay.updateSpectrum(bands) }

        do {
            try session.start()
            try capture.start(deviceUID: Prefs.string(Prefs.inputDeviceUID))
        } catch {
            session.cancel()
            capture.stop()
            overlay.showStatus(error.localizedDescription, hideAfter: Self.errorStatusDuration)
            return
        }

        self.session = session
        setState(.recording)
        overlay.showRecording()
        Sounds.play()
    }

    func stop() {
        guard state == .recording, let session else { return }
        setState(.finishing)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopDrainDelay) { [weak self] in
            // Esc or a broken connection may have ended this dictation during the drain.
            guard let self, self.session === session else { return }
            self.capture.stop()
            self.overlay.showProcessing()
            Sounds.play()
            session.finish { [weak self] result in self?.handleFinish(result) }
        }
    }

    func cancel() {
        guard state != .idle else { return }
        capture.stop()
        session?.cancel()
        session = nil
        setState(.idle)
        overlay.hide()
    }

    private func handleFinish(_ result: Result<GeminiLiveResult, Error>) {
        session = nil
        setState(.idle)
        switch result {
        case .success(let output):
            deliver(output)
        case .failure(let error):
            overlay.showStatus(error.localizedDescription, hideAfter: Self.errorStatusDuration)
        }
    }

    private func handleRuntimeFailure(_ error: Error) {
        guard state != .idle else { return }
        capture.stop()
        session = nil
        setState(.idle)
        overlay.showStatus(error.localizedDescription, hideAfter: Self.errorStatusDuration)
    }

    /// The connection broke off mid-recording: keep what was already said instead of discarding it.
    private func handleInterrupted(_ partial: GeminiLiveResult) {
        guard state != .idle else { return }
        capture.stop()
        session = nil
        setState(.idle)
        deliver(partial)
    }

    private func deliver(_ output: GeminiLiveResult) {
        UsageStore.shared.add(UsageRecord(
            date: Date(),
            audioSeconds: output.audioSeconds,
            usage: output.usage,
            characters: output.text.count,
            model: output.model
        ))
        let text = TranscriptionStyle.current.apply(to: output.text)
        guard !text.isEmpty else {
            if let interruption = output.interruption {
                overlay.showStatus(interruption, hideAfter: Self.errorStatusDuration)
            } else {
                overlay.showStatus(L10n.t("No speech recognized."))
            }
            return
        }
        overlay.hide()
        TextInserter.insert(text, target: targetApp) { [weak self] outcome in
            self?.report(outcome, interruption: output.interruption)
        }
    }

    private func report(_ outcome: TextInserter.Outcome, interruption: String?) {
        // A new dictation may already own the overlay by the time the paste check ends.
        guard state == .idle else { return }
        let message: String?
        switch outcome {
        case .copiedOnly:
            message = L10n.t("Copied to clipboard. Grant Accessibility to paste automatically.")
        case .notInserted:
            message = L10n.t("The text did not appear where you were typing. It is on the clipboard; press ⌘V to paste.")
        case .pasted:
            message = interruption.map { L10n.format("Connection dropped (%@). Inserted what was transcribed before it.", $0) }
        }
        if let message { overlay.showStatus(message, hideAfter: Self.errorStatusDuration) }
    }

    private func setState(_ next: State) {
        state = next
        HotkeyManager.shared.recordingDidChange(next == .recording)
    }
}

enum Sounds {
    /// The same soft cue for start and stop.
    static func play() {
        guard Prefs.bool(Prefs.interactionSounds) else { return }
        NSSound(named: NSSound.Name("Pop"))?.play()
    }
}
